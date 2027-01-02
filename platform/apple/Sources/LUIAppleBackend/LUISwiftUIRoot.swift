import Foundation
import Observation
import SwiftUI
import SwiftDraw
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct LUIModalPresentation: Identifiable, Equatable {
    let model: LUINodeModel
    let rootID: Int
    let anchorID: Int

    var id: Int { model.id }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model === rhs.model && lhs.rootID == rhs.rootID && lhs.anchorID == rhs.anchorID
    }
}

@Observable
@MainActor
final class LUIModalPresentationStore {
    private(set) var item: LUIModalPresentation?
    var nestedSheets: [Int: LUIModalPresentation] = [:]
    var nestedDialogs: [Int: LUIModalPresentation] = [:]
    private var interactiveDismissalID: Int?
    private var dialogActionID: Int?
    private var pendingNestedDialogDismissalIDs: Set<Int> = []
    // A node interactively dismissed in SwiftUI stays mounted on the wire
    // until the reducer consumes the dismiss event; teardown patches can
    // re-assert it (already stripped of children) in the meantime, which
    // would re-present it on another path. Suppress that id until the wire
    // stops reporting it.
    private var pendingDismissalID: Int?
    // The slot can only hold one modal, so a sheet->dialog (or dialog->sheet)
    // swap arrives as a single mutation. Asserting both transitions at once
    // makes UIKit race a sheet teardown against an alert presentation on the
    // same context — on iOS 26 the second presentation is rejected and takes
    // the first down with it. Swaps clear the slot first and re-assert the
    // next presentation on a later runloop turn, which is the supported
    // present-after-dismiss idiom.
    private var deferredPresentation: LUIModalPresentation?
    private var deferScheduled = false
    @ObservationIgnored private var synchronizationClearDepth = 0

    fileprivate var isSynchronizingActiveClear: Bool {
        synchronizationClearDepth > 0
    }

    func synchronize(with item: LUIModalPresentation?) {
        if let pendingDismissalID, item?.id == pendingDismissalID { return }
        pendingDismissalID = nil
        if deferScheduled {
            // A teardown-turn swap is already queued; fold the latest wire
            // state into the pending presentation.
            deferredPresentation = item
            return
        }
        guard self.item?.id != item?.id else { return }
        if item == nil {
            dialogActionID = nil
        }
        if self.item != nil {
            deferredPresentation = item
            deferScheduled = true
            clearActiveItemForSynchronization()
            Task { @MainActor [weak self] in
                guard let self else { return }
                deferScheduled = false
                let next = deferredPresentation
                deferredPresentation = nil
                self.item = next
            }
            return
        }
        self.item = item
    }

    private func clearActiveItemForSynchronization() {
        synchronizationClearDepth += 1
        defer { synchronizationClearDepth -= 1 }
        self.item = nil
    }

    func updateFromPresentation(_ item: LUIModalPresentation?) {
        // This setter serves the .sheet binding only. A sheet->dialog swap
        // leaves the old sheet's teardown racing a freshly asserted dialog:
        // when the sheet's dismissal lands it must neither wipe the new
        // presentation nor mark the dialog as interactively dismissed.
        if item == nil {
            guard self.item?.model.kind == .sheet else { return }
            if let presentedID = self.item?.id {
                interactiveDismissalID = presentedID
                pendingDismissalID = presentedID
            }
        }
        self.item = item
    }

    func beginDialogAction(_ id: Int) {
        dialogActionID = id
    }

    func dismissDialogFromPresentation(expectedID: Int? = nil) -> Int? {
        guard let presentation = item,
              expectedID == nil || presentation.id == expectedID else { return nil }
        let presentedID = presentation.id
        pendingDismissalID = presentedID
        item = nil
        if dialogActionID == presentedID {
            dialogActionID = nil
            return nil
        }
        return presentedID
    }

    func dismissNestedDialog(parentSheetID: Int, expectedID: Int? = nil) -> Int? {
        guard let presentation = nestedDialogs[parentSheetID],
              expectedID == nil || presentation.id == expectedID else { return nil }
        nestedDialogs.removeValue(forKey: parentSheetID)
        pendingNestedDialogDismissalIDs.insert(presentation.id)
        if dialogActionID == presentation.id {
            dialogActionID = nil
            return nil
        }
        return presentation.id
    }

    func suppressesNestedDialog(_ id: Int) -> Bool {
        pendingNestedDialogDismissalIDs.contains(id)
    }

    func reconcilePendingNestedDialogs(encountered: Set<Int>) {
        pendingNestedDialogDismissalIDs.formIntersection(encountered)
    }

    func consumeInteractiveDismissal() -> Int? {
        defer { interactiveDismissalID = nil }
        return interactiveDismissalID
    }
}

struct LUIFilePreviewPresentation: Identifiable, Equatable {
    let nodeID: Int
    let rootID: Int
    let url: URL

    var id: Int { nodeID }
}

/// Like `LUIModalPresentationStore`, an interactively closed preview stays
/// mounted on the wire until the reducer consumes the Dismiss event, so a
/// re-sync in that window must not reassert it.
@Observable
@MainActor
final class LUIFilePreviewStore {
    private(set) var item: LUIFilePreviewPresentation?
    private var pendingDismissalID: Int?

    func synchronize(with item: LUIFilePreviewPresentation?) {
        if let pendingDismissalID, item?.id == pendingDismissalID { return }
        pendingDismissalID = nil
        guard self.item != item else { return }
        self.item = item
    }

    func dismissFromPresentation() -> Int? {
        guard let presentedID = item?.id else { return nil }
        pendingDismissalID = presentedID
        item = nil
        return presentedID
    }
}

public struct LUISwiftUIRoot: View {
    private let backend: LUIAppleBackend
    private let rootID: Int
    @Environment(\.luiSemanticColors) private var semanticColors
    @Environment(\.luiStyleVariables) private var styleVariables
    @Environment(\.colorScheme) private var colorScheme

    public init(backend: LUIAppleBackend, rootID: Int) {
        self.backend = backend
        self.rootID = rootID
    }

    public var body: some View {
        rootContent
            .frame(
                maxWidth: .infinity,
                maxHeight: .infinity,
                alignment: .topLeading
            )
            .background {
                if backend.model(id: rootID)?.property(.environmentEnabled)?.boolValue == true {
                    GeometryReader { geometry in
                        Color.clear.onChange(of: HostAppearance(width: geometry.size.width, scheme: colorScheme),
                                             initial: true) { _, value in
                            backend.reportEnvironment(node: rootID, width: value.width, dark: value.scheme == .dark)
                        }
                    }
                }
            }
    }

    private struct HostAppearance: Equatable {
        let width: CGFloat
        let scheme: ColorScheme
    }

    private var rootContent: some View {
        LUIAnyNodeView(nodeID: rootID, backend: backend).equatable()
            .sheet(item: sheetBinding, onDismiss: didDismissSheet) { presentation in
                LUIModalSurfaceContent(model: presentation.model, backend: backend)
                    .luiSheetScope(semanticColors: semanticColors, colorScheme: colorScheme,
                                   styleVariables: styleVariables)
            }
            .luiFilePreview(filePreviewBinding)
            .modifier(LUIDialogPresentationModifier(anchorID: rootID, backend: backend))
    }

    private var sheetBinding: Binding<LUIModalPresentation?> {
        Binding(
            get: {
                guard let item = backend.modalPresentation.item,
                      item.rootID == rootID,
                      item.model.kind == .sheet else { return nil }
                return item
            },
            set: { backend.modalPresentation.updateFromPresentation($0) }
        )
    }

    private func didDismissSheet() {
        guard let nodeID = backend.modalPresentation.consumeInteractiveDismissal() else {
            return
        }
        try? backend.performDismiss(node: nodeID)
    }

    private var filePreviewBinding: Binding<URL?> {
        Binding(
            get: {
                guard let item = backend.filePreviewPresentation.item,
                      item.rootID == rootID else { return nil }
                return item.url
            },
            set: { url in
                guard url == nil,
                      backend.filePreviewPresentation.item?.rootID == rootID,
                      let nodeID = backend.filePreviewPresentation
                        .dismissFromPresentation() else { return }
                try? backend.performDismiss(node: nodeID)
            }
        )
    }
}

/// Hosts modal presentations (dialogs and sheets) for a traversal root on an
/// arbitrary view. Use this when the app's structure mounts several
/// `LUISwiftUIRoot`s under one backend root (e.g. a sectioned gallery where
/// each detail page is a separate root): modals anchor to the traversal root,
/// so a detail root's own `LUISwiftUIRoot` can never present them.
public struct LUIModalHostModifier: ViewModifier {
    private let rootID: Int
    private let backend: LUIAppleBackend

    public init(rootID: Int, backend: LUIAppleBackend) {
        self.rootID = rootID
        self.backend = backend
    }

    @Environment(\.luiSemanticColors) private var semanticColors
    @Environment(\.luiStyleVariables) private var styleVariables
    @Environment(\.colorScheme) private var colorScheme

    public func body(content: Content) -> some View {
        content
            .sheet(item: sheetBinding, onDismiss: didDismissSheet) { presentation in
                LUIModalSurfaceContent(model: presentation.model, backend: backend)
                    .luiSheetScope(semanticColors: semanticColors, colorScheme: colorScheme,
                                   styleVariables: styleVariables)
            }
            .luiFilePreview(filePreviewBinding)
            .modifier(LUIDialogPresentationModifier(anchorID: rootID, backend: backend))
    }

    private var filePreviewBinding: Binding<URL?> {
        Binding(
            get: {
                guard let item = backend.filePreviewPresentation.item,
                      item.rootID == rootID else { return nil }
                return item.url
            },
            set: { url in
                guard url == nil,
                      backend.filePreviewPresentation.item?.rootID == rootID,
                      let nodeID = backend.filePreviewPresentation
                        .dismissFromPresentation() else { return }
                try? backend.performDismiss(node: nodeID)
            }
        )
    }

    private var sheetBinding: Binding<LUIModalPresentation?> {
        Binding(
            get: {
                guard let item = backend.modalPresentation.item,
                      item.rootID == rootID,
                      item.model.kind == .sheet else { return nil }
                return item
            },
            set: { backend.modalPresentation.updateFromPresentation($0) }
        )
    }

    private func didDismissSheet() {
        guard let nodeID = backend.modalPresentation.consumeInteractiveDismissal() else {
            return
        }
        try? backend.performDismiss(node: nodeID)
    }
}

private struct LUIDialogPresentationModifier: ViewModifier {
    let anchorID: Int
    let backend: LUIAppleBackend
    var parentSheetID: Int?
    @Environment(\.luiSemanticColors) private var semanticColors
    @Environment(\.luiStyleVariables) private var styleVariables
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .alert(dialogTitle, isPresented: dialogBinding(for: .alert)) {
                if let presentation = dialogPresentation {
                    LUIDialogActions(presentation: presentation, backend: backend, parentSheetID: parentSheetID)
                }
            } message: {
                if let presentation = dialogPresentation {
                    Text(verbatim: LUIDialogContentPolicy.message(
                        dialog: presentation.model,
                        backend: backend
                    ))
                }
            }
            .confirmationDialog(
                dialogTitle,
                isPresented: dialogBinding(for: .confirmationDialog),
                titleVisibility: .visible
            ) {
                if let presentation = dialogPresentation {
                    LUIDialogActions(presentation: presentation, backend: backend, parentSheetID: parentSheetID)
                }
            } message: {
                if let presentation = dialogPresentation {
                    Text(verbatim: LUIDialogContentPolicy.message(
                        dialog: presentation.model,
                        backend: backend
                    ))
                }
            }
            .sheet(isPresented: customSurfaceBinding) {
                if let presentation = dialogPresentation {
                    LUIDialogCustomSurface(presentation: presentation, backend: backend, parentSheetID: parentSheetID)
                        .luiSheetScope(semanticColors: semanticColors, colorScheme: colorScheme,
                                       styleVariables: styleVariables)
                }
            }
    }

    private var dialogPresentation: LUIModalPresentation? {
        if let parentSheetID {
            return backend.modalPresentation.nestedDialogs[parentSheetID]
        }
        guard let item = backend.modalPresentation.item,
              item.anchorID == anchorID,
              item.model.kind == .dialog else { return nil }
        return item
    }

    private func dismissDialogFromPresentation(expectedID: Int?) -> Int? {
        if let parentSheetID {
            return backend.modalPresentation.dismissNestedDialog(
                parentSheetID: parentSheetID,
                expectedID: expectedID
            )
        }
        return backend.modalPresentation.dismissDialogFromPresentation(expectedID: expectedID)
    }

    private var usesCustomSurface: Bool {
        guard let presentation = dialogPresentation else { return false }
        return LUIDialogContentPolicy.hasRichContent(
            dialog: presentation.model,
            backend: backend
        )
    }

    private var customSurfaceBinding: Binding<Bool> {
        let presentedID = dialogPresentation?.id
        return Binding(
            get: { usesCustomSurface },
            set: { isPresented in
                guard !isPresented,
                      let nodeID = dismissDialogFromPresentation(expectedID: presentedID)
                else { return }
                try? backend.performDismiss(node: nodeID)
            }
        )
    }

    private var dialogTitle: String {
        dialogPresentation?.model.text ?? ""
    }

    private func dialogBinding(for style: LUIDialogPresentationStyle) -> Binding<Bool> {
        let presentedID = dialogPresentation?.id
        return Binding(
            get: {
                guard let presentation = dialogPresentation,
                      !backend.modalPresentation.isSynchronizingActiveClear,
                      !usesCustomSurface else { return false }
                return LUIDialogContentPolicy.presentationStyle(
                    styleClass: presentation.model.derived.styleClass
                ) == style
            },
            set: { isPresented in
                guard !isPresented,
                      let nodeID = dismissDialogFromPresentation(expectedID: presentedID)
                else { return }
                try? backend.performDismiss(node: nodeID)
            }
        )
    }
}

enum LUIDialogPresentationStyle: Equatable {
    case alert
    case confirmationDialog
}

@MainActor
enum LUIDialogContentPolicy {
    static func presentationStyle(styleClass: String?) -> LUIDialogPresentationStyle {
        guard let styleClass else { return .alert }
        let tokens = styleClass.split(separator: " ")
        if tokens.contains("confirmation-dialog") || tokens.contains("action-sheet") {
            return .confirmationDialog
        }
        return .alert
    }

    /// Native alert/action-sheet presentations cannot render arbitrary
    /// children, so a dialog with non-text/non-button content falls back to a
    /// sheet surface that renders the subtree directly.
    static func hasRichContent(dialog: LUINodeModel, backend: LUIAppleBackend) -> Bool {
        dialog.children.contains { childID in
            guard let child = backend.model(id: childID) else { return false }
            return isRichContent(child, backend: backend)
        }
    }

    private static func isRichContent(_ node: LUINodeModel, backend: LUIAppleBackend) -> Bool {
        if node.kind == .button { return false }
        if node.kind != .text { return true }
        return node.children.contains { childID in
            guard let child = backend.model(id: childID) else { return false }
            return isRichContent(child, backend: backend)
        }
    }

    static func actionIDs(dialog: LUINodeModel, backend: LUIAppleBackend) -> [Int] {
        // Alert/confirmationDialog actions ignore .disabled, so disabled
        // buttons must not reach them (they'd look tappable but emit nothing).
        descendants(of: dialog, backend: backend) {
            $0.kind == .button && $0.isEnabled
        }
        .map(\.id)
    }

    static func nonCancelActionIDs(
        dialog: LUINodeModel,
        backend: LUIAppleBackend
    ) -> [Int] {
        actionIDs(dialog: dialog, backend: backend).filter { actionID in
            guard let action = backend.model(id: actionID) else { return false }
            return role(for: action) != .cancel
        }
    }

    static func cancelActionID(
        dialog: LUINodeModel,
        backend: LUIAppleBackend
    ) -> Int? {
        actionIDs(dialog: dialog, backend: backend).first { actionID in
            guard let action = backend.model(id: actionID) else { return false }
            return role(for: action) == .cancel
        }
    }

    static func message(dialog: LUINodeModel, backend: LUIAppleBackend) -> String {
        if let description = dialog.property(.description)?.stringValue,
           !description.isEmpty {
            return description
        }
        return descendants(of: dialog, backend: backend) { $0.kind == .text }
            .map(\.text)
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    static func role(for action: LUINodeModel) -> ButtonRole? {
        if action.text.localizedCaseInsensitiveCompare("Cancel") == .orderedSame {
            return .cancel
        }
        if action.buttonVariant == "destructive" ||
            ["Confirm", "Delete"].contains(where: {
                action.text.localizedCaseInsensitiveCompare($0) == .orderedSame
            }) {
            return .destructive
        }
        return nil
    }

    private static func descendants(
        of root: LUINodeModel,
        backend: LUIAppleBackend,
        matching predicate: (LUINodeModel) -> Bool
    ) -> [LUINodeModel] {
        root.children.flatMap { childID -> [LUINodeModel] in
            guard let child = backend.model(id: childID) else { return [] }
            return (predicate(child) ? [child] : []) + descendants(
                of: child,
                backend: backend,
                matching: predicate
            )
        }
    }
}

private struct LUIDialogActions: View {
    let presentation: LUIModalPresentation
    let backend: LUIAppleBackend
    var parentSheetID: Int?
    var dismissesOnPress = false

    private func dismissDialog() {
        if let parentSheetID {
            _ = backend.modalPresentation.dismissNestedDialog(
                parentSheetID: parentSheetID,
                expectedID: presentation.id
            )
        } else {
            _ = backend.modalPresentation.dismissDialogFromPresentation(expectedID: presentation.id)
        }
    }

    var body: some View {
        ForEach(
            LUIDialogContentPolicy.nonCancelActionIDs(
                dialog: presentation.model,
                backend: backend
            ),
            id: \.self
        ) { actionID in
            actionButton(actionID)
        }
        if let cancelActionID = LUIDialogContentPolicy.cancelActionID(
            dialog: presentation.model,
            backend: backend
        ) {
            actionButton(cancelActionID)
        }
    }

    @ViewBuilder
    private func actionButton(_ actionID: Int) -> some View {
        if let action = backend.model(id: actionID) {
            Button(action.text, role: LUIDialogContentPolicy.role(for: action)) {
                backend.modalPresentation.beginDialogAction(presentation.id)
                try? backend.performPress(node: actionID)
                if dismissesOnPress {
                    dismissDialog()
                }
            }
            .disabled(!action.isEnabled)
            .modifier(LUIOptionalAccessibilityHintModifier(hint: action.accessibilityHint(in: backend)))
            .accessibilityIdentifier(
                action.property(.accessibilityIdentifier)?.stringValue ?? ""
            )
        }
    }
}

/// Sheet-style surface for dialogs whose children the native
/// alert/confirmationDialog presentations cannot render. Non-button children
/// render directly; action buttons reuse `LUIDialogActions` and close the
/// sheet on press, matching the native presentations' dismiss-on-action
/// behavior.
private struct LUIDialogCustomSurface: View {
    let presentation: LUIModalPresentation
    let backend: LUIAppleBackend
    var parentSheetID: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !presentation.model.text.isEmpty {
                Text(verbatim: presentation.model.text)
                    .font(.headline)
            }
            if let description = presentation.model.property(.description)?.stringValue,
               !description.isEmpty {
                Text(verbatim: description)
            }
            ForEach(presentation.model.children, id: \.self) { childID in
                if backend.model(id: childID)?.kind != .button {
                    LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                        .environment(\.luiDialogButtonsExtracted, true)
                }
            }
            HStack(spacing: 12) {
                Spacer()
                LUIDialogActions(
                    presentation: presentation,
                    backend: backend,
                    parentSheetID: parentSheetID,
                    dismissesOnPress: true
                )
            }
        }
        .padding()
        .frame(
            width: presentation.model.property(.width).map { CGFloat($0.intValue ?? 0) },
            height: presentation.model.property(.height).map { CGFloat($0.intValue ?? 0) }
        )
    }
}

struct LUIRetainedNodeSnapshot: Equatable {
    let nodeID: Int
    let revision: Int
}

enum LUIDirectRevisionObservationPolicy {
    static func requiresRevision(_ kind: LUINodeKind) -> Bool {
        switch kind {
        case .avatar, .image, .mediaSurface:
            true
        default:
            false
        }
    }
}

enum LUIUnmodifiedNodePolicy {
    static func bypassesSurface(kind: LUINodeKind) -> Bool {
        // edge-inset bypasses the container surface: its surface props style
        // the pinned region instead (LUIEdgeInsetView applies the modifier).
        kind == .spacer || kind == .edgeInset || kind == .filePicker
    }
}

struct LUIAnyNodeView: View, Equatable {
    let nodeID: Int
    let backend: LUIAppleBackend
    @Environment(\.luiPresentedPopoverID) private var presentedPopoverID
    private let retainedSnapshot: LUIRetainedNodeSnapshot
    private static let probesEnabled = ProcessInfo.processInfo.environment["LOGSEQ_PERF"] != nil

    init(nodeID: Int, backend: LUIAppleBackend) {
        self.nodeID = nodeID
        self.backend = backend
        retainedSnapshot = LUIRetainedNodeSnapshot(
            nodeID: nodeID,
            revision: backend.model(id: nodeID)?.revision
                ?? backend.extensionModel(id: nodeID)?.revision
                ?? -1
        )
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.backend === rhs.backend && lhs.retainedSnapshot == rhs.retainedSnapshot
    }

    private func perfProbe() -> Int {
        guard Self.probesEnabled else { return 0 }
        let kind =
            backend.model(id: nodeID) != nil
            ? "n" : (backend.extensionModel(id: nodeID) != nil ? "e" : "nil")
        FileHandle.standardError.write(
            "PERF any id=\(nodeID) kind=\(kind) t=\(CFAbsoluteTimeGetCurrent())\n"
                .data(using: .utf8)!)
        return 1
    }

    @ViewBuilder
    var body: some View {
        let _ = perfProbe()
        if let model = backend.model(id: nodeID), model.isUnmodifiedFragment {
            // Reactive fragments carry no surface or input behavior. Forward
            // their children so empty fragments create no native layout slot.
            ForEach(model.visibleChildren, id: \.self) { childID in
                LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
            }
        } else if backend.model(id: nodeID)?.property(.display)?.stringValue != "none",
           backend.extensionModel(id: nodeID)?.properties["display"]?.stringValue != "none" {
            nodeContent
                .modifier(LUIFrameReportModifier(nodeID: nodeID, backend: backend))
                .modifier(LUIAnchoredPopoverModifier(nodeID: nodeID, backend: backend))
        }
    }

    @ViewBuilder
    private var nodeContent: some View {
        Group {
            if let model = backend.model(id: nodeID) {
                if model.kind != .popover || !model.hasNativePopoverAnchor
                    || presentedPopoverID == model.id {
                    LUINodeView(model: model, backend: backend)
                }
            } else if let model = backend.extensionModel(id: nodeID) {
                LUIExtensionNodeView(model: model, backend: backend)
            }
        }
    }
}

/// Feeds `LUIAppleBackend.reportNodeFrame` with each node's frame in the
/// scene's global coordinate space. The geometry probe only mounts while
/// `frameReportingEnabled` is set (and collection isn't suspended);
/// `frameReporting` is observable, so toggling the flag mounts every probe
/// and the first layout pass repopulates `nodeFrames` for a mid-session
/// attach.
private struct LUIFrameReportModifier: ViewModifier {
    let nodeID: Int
    let backend: LUIAppleBackend
    /// Hoisted toolbar children report `.global` frames in the toolbar's
    /// own coordinate space — wrong for window-space consumers
    /// (hit-testing, imperative rects), so they report nothing; their own
    /// SwiftUI gestures already deliver the correct action.
    @Environment(\.luiInHoistedToolbar) private var inHoistedToolbar

    @ViewBuilder
    func body(content: Content) -> some View {
        if (backend.frameReporting.isEnabled || backend.frameReporting.eventsEnabled) && !backend.frameReporting.isSuspended,
           !inHoistedToolbar {
            content.modifier(LUIMountedFrameReportModifier(nodeID: nodeID, backend: backend))
        } else {
            content
        }
    }
}

/// Allocate producer state only while frame collection is enabled.
private struct LUIMountedFrameReportModifier: ViewModifier {
    let nodeID: Int
    let backend: LUIAppleBackend
    @State private var reporter = LUIFrameReporter()

    @ViewBuilder
    func body(content: Content) -> some View {
        // The lookup observes membership, including same-ID model replacement.
        // Keep one content shape even while its retained owner is absent.
        let owner = backend.frameOwner(nodeID: nodeID, source: reporter.source)
        let _ = reporter.represent(owner)
        content
            .onGeometryChange(for: LUIFrameSample?.self) { proxy in
                owner.map { LUIFrameSample(owner: $0, rect: proxy.frame(in: .global)) }
            } action: { sample in
                reporter.observe(sample)
            }
            .onAppear { reporter.activate(owner, backend: backend) }
            .onChange(of: owner) { _, next in reporter.activate(next, backend: backend) }
            .onDisappear {
                reporter.deactivate(owner)
            }
    }
}

private struct LUIExtensionNodeView: View {
    let model: LUIExtensionNodeModel
    let backend: LUIAppleBackend
    private static let probesEnabled = ProcessInfo.processInfo.environment["LOGSEQ_PERF"] != nil

    private func perfProbe() -> Int {
        guard Self.probesEnabled else { return 0 }
        let kids = model.children.prefix(6).map(String.init).joined(separator: ",")
        FileHandle.standardError.write(
            "PERF ext id=\(model.id) rev=\(model.revision) kids=[\(kids)] t=\(CFAbsoluteTimeGetCurrent())\n"
                .data(using: .utf8)!)
        return 1
    }

    var body: some View {
        let _ = perfProbe()
        let _ = model.revision
        backend.extensionView(nodeID: model.id)
    }
}

private struct LUINodeView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.luiTreeContext) private var treeContext
    @Environment(\.luiSemanticColors) private var semanticColors
    @Environment(\.luiTypography) private var typography
    @Environment(\.luiDialogButtonsExtracted) private var dialogButtonsExtracted
    @Environment(\.luiPinnedDrawerChrome) private var pinnedDrawerChrome

    /// In-content buttons tagged `drawer-toggle` are redundant while the
    /// pinned split view supplies the system collapse control.
    private var drawerToggleSuppressed: Bool {
        pinnedDrawerChrome
            && LUIDrawerToggleMarker.isDrawerToggle(
                styleClass: model.derived.styleClass)
    }

    var body: some View {
        let _ = LUIDirectRevisionObservationPolicy.requiresRevision(model.kind)
            ? model.revision : 0
        var view = content
        let usesSurfaceModifier = model.kind != .root && model.kind != .drawer
            && !model.kind.isModalSurface && model.kind != .filePreview
            && !LUIUnmodifiedNodePolicy.bypassesSurface(kind: model.kind)
            && model.kind != .resizable
        if model.supportsPointer && !usesSurfaceModifier {
            view = AnyView(view.modifier(LUIHoverEventsModifier(model: model, backend: backend)))
        }
        if model.kind != .root && model.kind != .drawer && !model.kind.isModalSurface && model.kind != .filePreview {
            if !LUIUnmodifiedNodePolicy.bypassesSurface(kind: model.kind) && model.kind != .resizable {
                view = AnyView(view.modifier(LUISurfaceModifier(model: model, backend: backend)))
            }
            if model.kind != .button && model.kind != .toggleButton && model.kind != .listItem
                && (model.accessibilityLabel(in: backend) != nil
                    || model.accessibilityHint(in: backend) != nil
                    || model.accessibilityIdentifier(in: backend) != nil) {
                view = AnyView(view.modifier(LUIAccessibilityModifier(model: model, backend: backend)))
            }
            if model.supportsAppear {
                view = AnyView(view.modifier(LUIAppearModifier(model: model, backend: backend)))
            }
        }
        view = AnyView(view.zIndex(Double(model.derived.zIndex)))
        if model.isTreeItem {
            view = AnyView(view.modifier(LUITreeItemModifier(model: model, backend: backend, context: treeContext)))
        }
        let hasAttachedContextMenu = model.childData.contextMenuID != nil
            && (model.kind != .button && model.kind != .toggleButton
                || model.derived.styleClassTokens.contains("context-menu-only"))
        if hasAttachedContextMenu || model.supportsContextMenu {
            view = AnyView(view.modifier(LUIContextMenuModifier(model: model, backend: backend)))
        }
        if model.derived.styleClassTokens.contains("retained-pane") {
            view = AnyView(view.modifier(LUIRetainedPaneModifier(model: model)))
        }
        if model.derived.themeScope.applies {
            view = AnyView(view.modifier(LUIThemeScopeModifier(model: model)))
        }
        if model.kind != .scroll && backend.hostQueries.scrollQueries.contains(model.id) {
            view = AnyView(view.modifier(LUIHostScrollTargetModifier(model: model, backend: backend)))
        }
        return view
    }

    // Each wire node has a stable ID and one concrete control kind. Erase only
    // this dynamic dispatch boundary, rather than building a giant conditional type.
    private var content: AnyView {
        switch model.kind {
        case .root:
            guard let childID = model.children.first else { return AnyView(EmptyView()) }
            return AnyView(LUIAnyNodeView(nodeID: childID, backend: backend).equatable())
        case .row:
            return AnyView(LUIRowView(model: model, backend: backend))
        case .tabs:
            if LUISegmentedTabsView.supports(model: model) {
                return AnyView(LUISegmentedTabsView(model: model, backend: backend))
            }
            return AnyView(LUIHorizontalGroupView(model: model, backend: backend))
        case .toggleGroup:
            return AnyView(LUIHorizontalGroupView(model: model, backend: backend))
        case .buttonGroup, .breadcrumb, .pagination:
            return AnyView(LUIHorizontalGroupView(model: model, backend: backend))
        case .bottomTabs:
            return AnyView(LUIBottomTabsView(model: model, backend: backend))
        case .bottomTab:
            return AnyView(
                ScrollView {
                    VStack(
                        alignment: .leading,
                        spacing: CGFloat(model.property(.gap)?.intValue ?? 0)
                    ) {
                        children
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
            )
        case .list:
            return AnyView(LUIListView(model: model, backend: backend)
                .modifier(LUIDialogPresentationModifier(anchorID: model.id, backend: backend)))
        case .column:
            return AnyView(LUIColumnView(model: model, backend: backend))
        case .virtualList:
            if model.property(.virtualTotalCount) != nil {
                return AnyView(LUISparseVirtualListView(model: model, backend: backend))
            }
            return AnyView(LUIVirtualListView(model: model, backend: backend))
        case .grid:
            return AnyView(LUIGridView(model: model, backend: backend))
        case .stack, .panel, .card:
            return AnyView(LUIStackView(model: model, backend: backend))
        case .edgeInset:
            return AnyView(LUIEdgeInsetView(model: model, backend: backend))
        case .overlay:
            return AnyView(LUIOverlayView(model: model, backend: backend))
        case .viewThatFits:
            return AnyView(LUIViewThatFitsView(model: model, backend: backend))
        case .alert:
            return AnyView(LUIAlertView(model: model, backend: backend))
        case .bubble:
            return AnyView(LUIBubbleView(model: model, backend: backend))
        case .box:
            return AnyView(
                LUIFlowContainerView(model: model, backend: backend,
                    layout: VStackLayout(alignment: .leading,
                        spacing: CGFloat(model.property(.gap)?.intValue ?? 0))) { paintOrder in
                ForEach(model.visibleChildren.filter {
                    !model.isHiddenFlowChild($0) && model.childData.layout[$0]?.derived.absoluteInsets == nil
                }, id: \.self) { childID in
                    LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                        .zIndex(paintOrder[childID] ?? 0)
                }
            }
            )
        case .text:
            return AnyView(LUITextView(model: model, backend: backend))
        case .heading:
            if hasTextRole {
                return AnyView(LUITextView(model: model, backend: backend)
                    .accessibilityAddTraits(.isHeader))
            }
            return AnyView(
                LUIQueryableText(model: model, backend: backend) {
                    Text(verbatim: model.text)
                        .luiTypography(typography)
                        .multilineTextAlignment(textAlignment)
                        .font(typography.font(base: LUIHeadingTypography.isBold(level: headingLevel)
                            ? headingFont.weight(.bold) : headingFont))
                        .luiTypographyMetrics(typography, baseSize: headingSize)
                        .lineLimit(LUITextLinePolicy.lineLimit(
                            styleClass: model.derived.styleClass))
                }
                    .accessibilityAddTraits(.isHeader)
                    .modifier(LUIScrollHeadingModifier(title: model.text,
                        enabled: model.derived.styleClassTokens.contains("scroll-section-title")))
            )
        case .paragraph:
            if hasTextRole { return AnyView(LUITextView(model: model, backend: backend)) }
            return AnyView(LUIQueryableText(model: model, backend: backend) {
                Text(verbatim: model.text)
                    .luiTypography(typography)
                    .multilineTextAlignment(textAlignment)
                    .font(typography.font(base: .body))
                    .luiTypographyMetrics(typography, baseSize: 17)
                    .lineLimit(LUITextLinePolicy.lineLimit(
                        styleClass: model.derived.styleClass))
            })
        case .label:
            if hasTextRole { return AnyView(LUITextView(model: model, backend: backend)) }
            return AnyView(LUIQueryableText(model: model, backend: backend) {
                Text(verbatim: model.text)
                    .luiTypography(typography)
                    .font(typography.font(base: .body))
                    .luiTypographyMetrics(typography, baseSize: 17)
                    .lineLimit(LUITextLinePolicy.lineLimit(
                        styleClass: model.derived.styleClass))
            })
        case .button:
            if dialogButtonsExtracted || drawerToggleSuppressed { return AnyView(EmptyView()) }
            return AnyView(LUIButtonView(model: model, backend: backend))
        case .toggleButton:
            if dialogButtonsExtracted || drawerToggleSuppressed { return AnyView(EmptyView()) }
            return AnyView(LUIButtonView(model: model, backend: backend, isToggle: true))
        case .textField, .secureField, .input, .searchField, .textarea:
            return AnyView(LUITextControlView(model: model, backend: backend)
                .id(ObjectIdentifier(model)))
        case .select:
            return AnyView(LUISelectView(model: model, backend: backend))
        case .combobox:
            return AnyView(LUIComboboxView(model: model, backend: backend))
        case .dropdownMenu:
            return AnyView(LUIDropdownMenuView(model: model, backend: backend))
        case .contextMenu:
            return AnyView(EmptyView())
        case .tooltip:
            return AnyView(LUITooltipLabel(model: model))
        case .toast:
            return AnyView(LUIToastView(model: model, backend: backend))
        case .toolbar:
            return AnyView(LUIToolbarView(model: model, backend: backend))
        case .accordion:
            return AnyView(LUIAccordionView(model: model, backend: backend))
        case .dialog, .sheet:
            return AnyView(EmptyView())
        case .filePicker:
            return AnyView(LUIFilePickerView(model: model, backend: backend))
        case .menuItem:
            return AnyView(LUIMenuItemView(model: model, backend: backend))
        case .menuTrigger:
            return AnyView(LUIMenuTriggerView(model: model, backend: backend))
        case .listItem:
            return AnyView(LUIListItemView(model: model, backend: backend, hasNodeSurface: true))
        case .listSection, .listSectionHeader, .listSectionFooter:
            return AnyView(
                VStack(
                    alignment: .leading,
                    spacing: CGFloat(model.property(.gap)?.intValue ?? 0)
                ) {
                    ForEach(model.flowChildren, id: \.self) { childID in
                        LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                    }
                }
            )
        case .swipeActions:
            return AnyView(EmptyView())
        case .swipeAction:
            return AnyView(LUISwipeActionView(model: model, backend: backend))
        case .table:
            return AnyView(LUITableView(model: model, backend: backend))
        case .tree:
            return AnyView(LUITreeView(model: model, backend: backend))
        case .resizable:
            return AnyView(LUIResizableView(model: model, backend: backend))
        case .split:
            return AnyView(LUISplitView(model: model, backend: backend))
        case .drawer:
            return AnyView(LUIDrawerView(model: model, backend: backend))
        case .tableRow:
            return AnyView(LUITableRowView(
                model: model,
                backend: backend,
                isLast: true,
                cellGap: model.property(.gap)?.intValue ?? 0
            ))
        case .tableCell:
            return AnyView(LUITableCellView(model: model, backend: backend))
        case .avatar:
            return AnyView(LUIAvatarView(model: model, backend: backend))
        case .image:
            return AnyView(LUIImageView(model: model, backend: backend))
        case .mediaSurface:
            return AnyView(LUIMediaSurfaceView(model: model, backend: backend))
        case .link:
            return AnyView(LUILinkView(model: model, backend: backend))
        case .fileImage:
            return AnyView(LUIFileImageView(model: model, backend: backend))
        case .filePreview:
            return AnyView(EmptyView())
        case .popover:
            return AnyView(
                VStack(
                    alignment: .leading,
                    spacing: CGFloat(model.property(.gap)?.intValue ?? 0)
                ) {
                    ForEach(model.flowChildren, id: \.self) { childID in
                        LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                    }
                }
            )
        case .stepper:
            return AnyView(LUIStepperView(model: model, backend: backend))
        case .step:
            return AnyView(Text(verbatim: model.text))
        case .timeline:
            return AnyView(LUITimelineView(model: model, backend: backend))
        case .timelineItem:
            return AnyView(LUITimelineItemView(model: model, backend: backend))
        case .inputGroup:
            return AnyView(LUIInputGroupView(model: model, backend: backend))
        case .inputGroupActions:
            return AnyView(LUIInputGroupActionsView(model: model, backend: backend))
        case .checkbox:
            return AnyView(LUICheckboxView(model: model, backend: backend))
        case .switchControl, .toggle:
            return AnyView(LUIBinaryToggleView(model: model, backend: backend))
        case .radioGroup:
            return AnyView(LUIRadioGroupView(model: model, backend: backend))
        case .radio:
            return AnyView(
                Button {
                    try? backend.performChange(node: model.id)
                } label: {
                    #if os(iOS)
                    HStack {
                        Text(verbatim: model.text)
                            .opacity(model.property(.labelOpacity)?.doubleValue ?? 1)
                        Spacer()
                        if model.isChecked {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                        }
                    }
                    #else
                    Label {
                        Text(model.text)
                            .opacity(model.property(.labelOpacity)?.doubleValue ?? 1)
                    } icon: {
                        Image(systemName: model.isChecked ? "circle.inset.filled" : "circle")
                    }
                    #endif
                }
                .buttonStyle(.plain)
                .disabled(!model.isEnabled)
                .frame(minHeight: minimumTouchHeight)
                .accessibilityAddTraits(model.isChecked ? .isSelected : [])
            )
        case .slider:
            let value = Binding<Double>(
                get: {
                    min(max(model.sliderValue, model.sliderRange.lowerBound), model.sliderRange.upperBound)
                },
                set: { try? backend.performValueChange(node: model.id, value: $0) }
            )
            if let step = model.sliderStep {
                return AnyView(
                    Slider(value: value, in: model.sliderRange, step: step)
                        .tint(foregroundTint)
                        .disabled(!model.isEnabled)
                        .frame(minHeight: minimumTouchHeight)
                )
            }
            return AnyView(
                Slider(value: value, in: model.sliderRange)
                    .tint(foregroundTint)
                    .disabled(!model.isEnabled)
                    .frame(minHeight: minimumTouchHeight)
            )
        case .numberStepper:
            return AnyView(LUINumberStepperView(model: model, backend: backend))
        case .progress:
            return AnyView(
                ProgressView(value: model.progressFraction)
                    .tint(foregroundTint)
                    .accessibilityValue(Text(progressAccessibilityValue))
            )
        case .paint:
            return AnyView(LUIPaintCanvas(operations: model.property(.paintOps)?.paintOperations ?? []))
        case .divider:
            return AnyView(LUISeparatorView(model: model))
        case .scroll:
            return AnyView(LUIHostedScrollView(model: model, backend: backend, children: visibleChildren))
        case .spacer:
            return AnyView(Spacer())
        case .spinner:
            return AnyView(
                LUIActivitySpinnerView(style: model.spinnerStyle)
                    .scaleEffect(spinnerScale)
                    .frame(
                        width: CGFloat(model.spinnerWidth),
                        height: CGFloat(model.spinnerHeight)
                    )
                    .clipped()
            )
        case .icon:
            return AnyView(
                LUIIconImage(
                    source: backend.iconSource(for: model.iconName),
                    bundle: backend.appIconBundle,
                    size: CGFloat(model.iconHeight)
            )
                .scaledToFit()
                .frame(
                    width: CGFloat(model.iconWidth),
                    height: CGFloat(model.iconHeight)
                )
            )
        case .statusBar:
            return AnyView(
                Text(verbatim: model.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(textAlignment)
                    .frame(maxWidth: .infinity, alignment: messageFrameAlignment)
            )
        case .kbd:
            return AnyView(
                Text(verbatim: model.text)
                    .luiTypography(typography)
                    .font(
                        typography.font(
                            base: .system(.caption2, design: .monospaced)
                        )
                    )
                    .luiTypographyMetrics(typography, baseSize: 11)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .foregroundStyle(.secondary)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.secondary.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(Color.secondary.opacity(0.3), lineWidth: 0.5)
                    )
            )
        }
    }

    @ViewBuilder
    private var children: some View {
        ForEach(visibleChildren.filter { !model.isHiddenFlowChild($0) }, id: \.self) { childID in
            LUIAnyNodeView(nodeID: childID, backend: backend)
                .equatable()
        }
    }

    private var visibleChildren: [Int] {
        model.visibleChildren
    }

    private var hasTextRole: Bool {
        LUIDesignTokens.textRoles.keys.contains { model.derived.styleClassTokens.contains($0) }
    }

    private var headingFont: Font {
        switch headingLevel {
        case 1: .largeTitle
        case 2: .title
        case 3: .title2
        case 4: .title3
        case 5: .headline
        default: .subheadline
        }
    }

    /// Point size of `headingFont` — the base `line-height` resolves
    /// against when a typography override applies.
    private var headingSize: CGFloat {
        switch headingLevel {
        case 1: 34
        case 2: 28
        case 3: 22
        case 4: 20
        case 5: 17
        default: 15
        }
    }

    private var headingLevel: Int {
        model.property(.headingLevel)?.intValue ?? 1
    }

    private var foregroundTint: Color? {
        LUIThemeColorResolver.color(
            model.property(.foreground)?.stringValue,
            semanticColors: semanticColors, foreground: true
        )
    }

    private var spinnerScale: CGFloat {
        let extent = max(CGFloat(model.spinnerWidth), CGFloat(model.spinnerHeight))
        guard extent > 0, extent < model.spinnerStyle.intrinsicExtent else {
            return 1
        }
        return extent / model.spinnerStyle.intrinsicExtent
    }

    private var progressAccessibilityValue: String {
        "\(Int((model.progressFraction * 100).rounded()))%"
    }

    private var minimumTouchHeight: CGFloat? {
        #if os(iOS)
        44
        #else
        nil
        #endif
    }

    private var textAlignment: TextAlignment {
        switch model.property(.textAlignment)?.stringValue {
        case "center": .center
        case "end": .trailing
        default: .leading
        }
    }

    private var messageFrameAlignment: Alignment {
        switch model.property(.textAlignment)?.stringValue {
        case "center": .center
        case "end": .trailing
        default: .leading
        }
    }
}

private struct LUIBottomTabsView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.luiInsideScroll) private var insideScroll

    private var destinations: [LUINodeModel] {
        model.children.compactMap { backend.model(id: $0) }
    }

    private var selection: Binding<Int> {
        Binding(
            get: {
                destinations.first(where: \.isSelected)?.id ?? destinations.first?.id ?? 0
            },
            set: { nodeID in
                guard let destination = backend.model(id: nodeID),
                      destination.isEnabled, destination.supportsPress else { return }
                try? backend.performPress(node: nodeID)
            }
        )
    }

    var body: some View {
        let tabs = TabView(selection: selection) {
            ForEach(destinations, id: \.id) { destination in
                LUIAnyNodeView(nodeID: destination.id, backend: backend).equatable()
                    .tag(destination.id)
                    .tabItem {
                        Group {
                            if destination.bottomTabIconName.isEmpty {
                                Text(verbatim: destination.bottomTabTitle)
                            } else {
                                Label {
                                    Text(verbatim: destination.bottomTabTitle)
                                } icon: {
                                    Image(systemName: destination.bottomTabSystemIconName)
                                }
                            }
                        }
                        // TabView has no per-tab disabled affordance; dim the
                        // item so a disabled destination doesn't look tappable
                        // (the selection setter still rejects it).
                        .opacity(destination.isEnabled ? 1 : 0.5)
                    }
            }
        }
        .accessibilityLabel(model.accessibilityLabel(in: backend) ?? "")

        // TabView has no intrinsic height; inside a ScrollView it collapses to
        // zero. With no explicit height, fill the nearest container (the host
        // scroll's visible frame) so callers don't have to guess a height.
        if insideScroll && model.surfaceHeight == nil {
            return AnyView(tabs.containerRelativeFrame(.vertical))
        }
        return AnyView(tabs)
    }
}

private struct LUIRetainedPaneModifier: ViewModifier {
    let model: LUINodeModel

    @ViewBuilder
    func body(content: Content) -> some View {
        if isRetainedPane {
            content
                .opacity(model.isSelected ? 1.0 : 0.0)
                .allowsHitTesting(model.isSelected)
                .accessibilityHidden(!model.isSelected)
        } else {
            content
        }
    }

    private var isRetainedPane: Bool {
        model.derived.styleClassTokens.contains("retained-pane")
    }
}

private struct LUIBinaryToggleView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.luiIsNativeFormRow) private var isNativeFormRow

    @ViewBuilder var body: some View {
        if LUIBinaryControlLayoutPolicy.usesAccentTint(
            isNativeFormRow: isNativeFormRow
        ) {
            toggle.tint(.accentColor)
        } else {
            toggle.tint(nil)
        }
    }

    @ViewBuilder private var toggle: some View {
        let control = Toggle(model.text, isOn: toggleBinding)
            .disabled(!model.isEnabled)
        #if os(macOS)
        if model.kind == .switchControl {
            control.toggleStyle(.switch)
        } else {
            control
        }
        #else
        control
        #endif
    }

    private var toggleBinding: Binding<Bool> {
        Binding(
            get: { model.isChecked },
            set: { try? backend.performToggle(node: model.id, checked: $0) }
        )
    }
}

private struct LUIAlertView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.text.isEmpty {
                Text(verbatim: model.text)
                    .font(.headline)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.children, id: \.self) { childID in
                    LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                }
            }
        }
        .fixedSize(
            horizontal: false,
            vertical: LUIVerticalContainerPolicy.usesIntrinsicHeight(kind: model.kind)
        )
    }
}

private struct LUIBubbleView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        LUIBubbleWidthLayout(isCapped: isCapped) {
            ZStack(alignment: reactionAlignment) {
                ZStack {
                    ForEach(model.children, id: \.self) { childID in
                        LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                    }
                }
                if !model.text.isEmpty {
                    Text(verbatim: model.text)
                        .font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule())
                        .overlay { Capsule().stroke(.separator, lineWidth: 1) }
                }
            }
        }
    }

    private var isCapped: Bool {
        model.property(.variant)?.stringValue != "ghost" && model.surfaceWidth == nil
    }

    private var reactionAlignment: Alignment {
        switch model.property(.textAlignment)?.stringValue {
        case "start": .bottomLeading
        case "center": .bottom
        default: .bottomTrailing
        }
    }
}

private struct LUIBubbleWidthLayout: Layout {
    let isCapped: Bool

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let maximum = isCapped ? proposal.width.map { $0 * 0.8 } : proposal.width
        let size = subview.sizeThatFits(
            ProposedViewSize(width: maximum, height: proposal.height)
        )
        return CGSize(
            width: maximum.map { min(size.width, $0) } ?? size.width,
            height: size.height
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        subviews.first?.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

private struct LUIContextMenuModifier: ViewModifier {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    @ViewBuilder
    func body(content: Content) -> some View {
        // Buttons normally consume their context-menu children as a primary
        // native Menu. `context-menu-only` keeps the primary action intact and
        // attaches the menu only to the platform context-menu gesture.
        let suppressesChildMenu =
            (model.kind == .button || model.kind == .toggleButton)
            && !model.derived.styleClassTokens.contains("context-menu-only")
        let attachedMenu: LUINodeModel? = suppressesChildMenu
            ? nil
            : model.childData.contextMenuID.flatMap { backend.model(id: $0) }
        let dispatchesCallback = model.supportsContextMenu
        if model.isEnabled, attachedMenu != nil || dispatchesCallback {
            #if os(macOS)
            // `.contextMenu` never sees right-clicks that land on Button/Menu
            // descendants — AppKit hit-tests an interactive control first. An
            // overlay NSView that claims secondary clicks reaches every spot
            // for both declared menus and callback-only context-menu hosts.
            content.overlay {
                LUIContextMenuCapture(
                    nodeID: model.id,
                    menu: attachedMenu,
                    dispatchesCallback: dispatchesCallback,
                    backend: backend
                )
            }
            #else
            if let menu = attachedMenu {
                let presented = content.contextMenu {
                    LUINativeMenuActions(model: menu, backend: backend)
                }
                if dispatchesCallback {
                    presented.simultaneousGesture(LongPressGesture().onEnded { _ in notifyLongPress() })
                } else {
                    presented
                }
            } else {
                content
                    .contentShape(Rectangle())
                    .onLongPressGesture { notifyLongPress() }
            }
            #endif
        } else {
            content
        }
    }

    #if !os(macOS)
    private func notifyLongPress() {
        guard model.isEnabled, model.supportsContextMenu else { return }
        try? backend.performContextMenuPress(
            node: model.id,
            x: 0,
            y: 0,
            modifiers: 8,
            button: 2,
            targetClass: model.derived.styleClass ?? ""
        )
    }
    #endif
}

#if os(macOS)
private struct LUIContextMenuCapture: NSViewRepresentable {
    let nodeID: Int
    let menu: LUINodeModel?
    let dispatchesCallback: Bool
    let backend: LUIAppleBackend

    func makeNSView(context: Context) -> LUIContextMenuNSView {
        let view = LUIContextMenuNSView()
        view.nodeID = nodeID
        view.menuModel = menu
        view.dispatchesCallback = dispatchesCallback
        view.backend = backend
        return view
    }

    func updateNSView(_ view: LUIContextMenuNSView, context: Context) {
        view.nodeID = nodeID
        view.menuModel = menu
        view.dispatchesCallback = dispatchesCallback
        view.backend = backend
    }
}

final class LUIContextMenuNSView: NSView {
    var nodeID: Int = 0
    var menuModel: LUINodeModel?
    var dispatchesCallback: Bool = false
    weak var backend: LUIAppleBackend?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point),
              (menuModel != nil || dispatchesCallback),
              let event = window?.currentEvent else {
            return nil
        }
        if event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
            return self
        }
        return nil
    }

    override func rightMouseDown(with event: NSEvent) {
        if dispatchesCallback {
            dispatchCallback(for: event)
        }
        if menuModel != nil {
            super.rightMouseDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard menuModel != nil else { return nil }
        let built = buildMenu()
        menu = built
        return built
    }

    // ctrl+click arrives as leftMouseDown on AppKit — dispatch the callback
    // and/or show the declared menu programmatically at the pointer.
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            if dispatchesCallback {
                dispatchCallback(for: event)
            }
            if let menu = buildMenu() {
                self.menu = menu
                defer { self.menu = nil }
                NSMenu.popUpContextMenu(menu, with: event, for: self)
            }
        } else {
            super.mouseDown(with: event)
        }
    }

    private func dispatchCallback(for event: NSEvent) {
        guard let backend else { return }
        let point = convert(event.locationInWindow, from: nil)
        var modifiers = 8
        if event.modifierFlags.contains(.control) { modifiers |= 1 }
        if event.modifierFlags.contains(.shift) { modifiers |= 2 }
        if event.modifierFlags.contains(.command) { modifiers |= 4 }
        if event.modifierFlags.contains(.option) { modifiers |= 16 }
        try? backend.performContextMenuPress(
            node: nodeID,
            x: Double(point.x),
            y: Double(point.y),
            modifiers: modifiers,
            button: 2,
            targetClass: backend.styleClass(of: nodeID) ?? ""
        )
    }

    private func buildMenu() -> NSMenu? {
        guard let model = menuModel, let backend else { return nil }
        let nsMenu = NSMenu()
        nsMenu.autoenablesItems = false
        populate(nsMenu, children: model.children, backend: backend)
        return nsMenu.numberOfItems > 0 ? nsMenu : nil
    }

    private func populate(_ nsMenu: NSMenu, children: [Int], backend: LUIAppleBackend) {
        for childID in children {
            guard let child = backend.model(id: childID) else { continue }
            switch child.kind {
            case .divider:
                nsMenu.addItem(.separator())
            case .menuItem:
                let item = NSMenuItem(
                    title: child.text.isEmpty
                        ? (child.accessibilityLabel(in: backend) ?? "")
                        : child.text,
                    action: #selector(LUIContextMenuAction.fire(_:)),
                    keyEquivalent: ""
                )
                item.target = actionProxy
                item.representedObject = child.id
                item.isEnabled = child.isEnabled
                nsMenu.addItem(item)
            case .menuTrigger:
                guard let submenu = child.children
                    .compactMap({ backend.model(id: $0) })
                    .first(where: { $0.kind == .dropdownMenu }) else { continue }
                let nested = NSMenu(title: child.text)
                nested.autoenablesItems = false
                populate(nested, children: submenu.children, backend: backend)
                guard nested.numberOfItems > 0 else { continue }
                let item = NSMenuItem(title: child.text, action: nil, keyEquivalent: "")
                item.submenu = nested
                item.isEnabled = child.isEnabled
                nsMenu.addItem(item)
            default:
                continue
            }
        }
    }

    private lazy var actionProxy = LUIContextMenuAction(backend: backend)
}

/// NSObject hop that forwards NSMenuItem activations to `performPress` —
/// NSMenu targets need an ObjC-visible selector.
private final class LUIContextMenuAction: NSObject {
    weak var backend: LUIAppleBackend?

    init(backend: LUIAppleBackend?) {
        self.backend = backend
    }

    @MainActor @objc func fire(_ item: NSMenuItem) {
        guard let node = item.representedObject as? Int else { return }
        try? backend?.performPress(node: node)
    }
}
#endif

private struct LUINativeMenuActions: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        ForEach(model.children, id: \.self) { childID in
            if let child = backend.model(id: childID) {
                switch child.kind {
                case .divider:
                    Divider()
                case .menuItem:
                    Button(role: child.buttonVariant == "destructive" ? .destructive : nil) {
                        try? backend.performPress(node: child.id)
                    } label: {
                        itemLabel(for: child)
                    }
                    .disabled(!child.isEnabled)
                    .accessibilityIdentifier(
                        child.property(.accessibilityIdentifier)?.stringValue ?? ""
                    )
                case .menuTrigger:
                    if let submenu = child.children
                        .compactMap({ backend.model(id: $0) })
                        .first(where: { $0.kind == .dropdownMenu }) {
                        Menu {
                            LUINativeMenuActions(model: submenu, backend: backend)
                        } label: {
                            itemLabel(for: child)
                        }
                        .disabled(!child.isEnabled)
                        .accessibilityLabel(triggerLabel(for: child))
                        .accessibilityIdentifier(
                            child.property(.accessibilityIdentifier)?.stringValue ?? ""
                        )
                    }
                default:
                    LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                }
            }
        }
    }

    private func triggerLabel(for item: LUINodeModel) -> String {
        let text = item.text
        if !text.isEmpty { return text }
        return item.accessibilityLabel(in: backend) ?? ""
    }

    private func itemLabel(for item: LUINodeModel) -> some View {
        Label {
            Text(verbatim: triggerLabel(for: item))
                .modifier(LUIMenuItemForegroundModifier(
                    model: item,
                    usesExplicitForeground: false
                ))
        } icon: {
            HStack(spacing: 4) {
                if item.isSelected || item.isChecked {
                    Image(systemName: "checkmark")
                }
                if !item.buttonIconName.isEmpty {
                    LUIIconImage(
                        source: backend.iconSource(for: item.buttonIconName),
                        bundle: backend.appIconBundle
                    )
                    .modifier(LUIMenuItemForegroundModifier(model: item))
                }
            }
        }
    }
}

private struct LUITreeContext: @unchecked Sendable {
    let treeID: Int
    let focus: FocusState<Int?>.Binding
}

private struct LUITreeContextKey: EnvironmentKey {
    static let defaultValue: LUITreeContext? = nil
}

private struct LUIIsNativeFormRowKey: EnvironmentKey {
    static let defaultValue = false
}

private struct LUIIsNativeListRowKey: EnvironmentKey {
    static let defaultValue = false
}

private struct LUIInHoistedToolbarKey: EnvironmentKey {
    static let defaultValue = false
}

private struct LUIInFusedCapsuleKey: EnvironmentKey {
    static let defaultValue = false
}

/// Mutable row-visibility sink a tracked `list` hands to descendant rows via
/// the environment; only accessed on the main actor.
private final class LUIListRowTracker: @unchecked Sendable {
    var onChange: ((Int, Bool) -> Void)?
    private var viewportFrame: CGRect?
    private var rowFrames: [Int: CGRect] = [:]
    private var visibleRows: Set<Int> = []

    func updateViewport(_ frame: CGRect) {
        viewportFrame = frame
        for rowID in rowFrames.keys { reevaluate(rowID) }
    }

    func updateRow(_ rowID: Int, frame: CGRect) {
        rowFrames[rowID] = frame
        reevaluate(rowID)
    }

    func removeRow(_ rowID: Int) {
        rowFrames[rowID] = nil
        guard visibleRows.remove(rowID) != nil else { return }
        onChange?(rowID, false)
    }

    private func reevaluate(_ rowID: Int) {
        guard let frame = rowFrames[rowID], let viewportFrame else { return }
        let visible = frame.intersects(viewportFrame)
        let wasVisible = visibleRows.contains(rowID)
        guard visible != wasVisible else { return }
        if visible {
            visibleRows.insert(rowID)
        } else {
            visibleRows.remove(rowID)
        }
        onChange?(rowID, visible)
    }
}

private struct LUIListRowTrackerKey: EnvironmentKey {
    static let defaultValue: LUIListRowTracker? = nil
}

private extension EnvironmentValues {
    var luiTreeContext: LUITreeContext? {
        get { self[LUITreeContextKey.self] }
        set { self[LUITreeContextKey.self] = newValue }
    }


    var luiIsNativeFormRow: Bool {
        get { self[LUIIsNativeFormRowKey.self] }
        set { self[LUIIsNativeFormRowKey.self] = newValue }
    }

    var luiIsNativeListRow: Bool {
        get { self[LUIIsNativeListRowKey.self] }
        set { self[LUIIsNativeListRowKey.self] = newValue }
    }

    var luiInHoistedToolbar: Bool {
        get { self[LUIInHoistedToolbarKey.self] }
        set { self[LUIInHoistedToolbarKey.self] = newValue }
    }

    var luiInFusedCapsule: Bool {
        get { self[LUIInFusedCapsuleKey.self] }
        set { self[LUIInFusedCapsuleKey.self] = newValue }
    }

    var luiListRowTracker: LUIListRowTracker? {
        get { self[LUIListRowTrackerKey.self] }
        set { self[LUIListRowTrackerKey.self] = newValue }
    }
}

private struct LUITreeView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @FocusState private var focusedNode: Int?
    @Environment(\.luiInsideScroll) private var insideScroll

    var body: some View {
        #if os(iOS)
        if insideScroll {
            // A nested scrolling List collapses inside an outer ScrollView;
            // lay rows out statically instead.
            flatContent
        } else {
            LUITreeOutlineList(model: model, backend: backend)
        }
        #else
        flatContent
        #endif
    }

    private var flatContent: some View {
        VStack(alignment: .leading, spacing: CGFloat(model.property(.gap)?.intValue ?? 0)) {
            ForEach(model.children, id: \.self) { childID in
                if let child = backend.model(id: childID) {
                    LUINodeView(model: child, backend: backend)
                }
            }
        }
        .environment(
            \.luiTreeContext,
            LUITreeContext(treeID: model.id, focus: $focusedNode)
        )
        .accessibilityElement(children: .contain)
        .onAppear {
            guard focusedNode == nil,
                  let items = try? backend.treeItemIDs(tree: model.id) else { return }
            let enabled = items.filter { backend.model(id: $0)?.isEnabled == true }
            focusedNode = enabled.first { backend.model(id: $0)?.isSelected == true }
                ?? enabled.first
        }
    }
}

#if os(iOS)
/// One row in the flattened outline: `children == nil` is a non-tree-item node
/// rendered in place; otherwise an expandable/collapsed outline row.
private struct LUITreeOutlineElement: Identifiable {
    let id: Int
    var children: [LUITreeOutlineElement]?
}

/// Native iOS outline: expandable rows become DisclosureGroups inside a
/// sidebar-styled List, so the disclosure chevron, expand animation, and row
/// chrome are all system-provided. The wire stays flat — collapsed items emit
/// no children, so expansion is bound to the model's `expanded` prop and taps
/// route through `performTreeTap` (press + toggle events) instead of
/// OutlineGroup's local expansion state.
private struct LUITreeOutlineList: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.luiSemanticColors) private var semanticColors

    var body: some View {
        List {
            ForEach(elements) { element in
                LUITreeOutlineRow(element: element, backend: backend)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(
            semanticColors["background"] == nil
                ? LUIListSurfacePolicy.scrollContentBackground : .hidden
        )
        .background(semanticColors["background"])
        .preference(
            key: LUIListSurfacePreferenceKey.self,
            value: semanticColors["background"] == nil
        )
        .accessibilityElement(children: .contain)
    }

    /// Rebuilds the outline from the flat pre-order wire list: `tree-level`
    /// marks depth, and children only exist when the model emits them.
    private var elements: [LUITreeOutlineElement] {
        struct Token {
            let nodeID: Int
            let level: Int?
        }

        var tokens: [Token] = []
        // `collect` re-queries `containsTreeItem` for sibling subtrees, so
        // memoize within this rebuild — an unmemoized walk rescans whole
        // branches and can degrade to O(depth × nodes) per evaluation.
        var treeItemCache: [Int: Bool] = [:]

        func containsTreeItem(_ nodeID: Int) -> Bool {
            if let cached = treeItemCache[nodeID] { return cached }
            let result = containsTreeItemUncached(nodeID)
            treeItemCache[nodeID] = result
            return result
        }

        func containsTreeItemUncached(_ nodeID: Int) -> Bool {
            guard let node = backend.model(id: nodeID) else { return false }
            if node.isTreeItem { return true }
            return node.children.contains(where: containsTreeItem)
        }

        func collect(_ nodeID: Int) {
            guard let node = backend.model(id: nodeID) else { return }
            if node.isTreeItem {
                tokens.append(Token(nodeID: nodeID, level: node.treeLevel ?? 1))
                for childID in node.children { collect(childID) }
            } else if containsTreeItem(nodeID) {
                for childID in node.children { collect(childID) }
            } else {
                tokens.append(Token(nodeID: nodeID, level: nil))
            }
        }

        for childID in model.children { collect(childID) }

        var index = 0
        func parseChildren(minLevel: Int) -> [LUITreeOutlineElement] {
            var result: [LUITreeOutlineElement] = []
            while index < tokens.count {
                let token = tokens[index]
                guard let level = token.level else {
                    index += 1
                    result.append(LUITreeOutlineElement(id: token.nodeID, children: nil))
                    continue
                }
                if level < minLevel { break }
                index += 1
                result.append(LUITreeOutlineElement(
                    id: token.nodeID,
                    children: parseChildren(minLevel: level + 1)
                ))
            }
            return result
        }

        return parseChildren(minLevel: 1)
    }
}

private struct LUITreeOutlineRow: View {
    let element: LUITreeOutlineElement
    let backend: LUIAppleBackend

    private var item: LUINodeModel? { backend.model(id: element.id) }

    var body: some View {
        if let children = element.children {
            if item?.supportsToggle == true {
                DisclosureGroup(isExpanded: expansion) {
                    ForEach(children) { child in
                        LUITreeOutlineRow(element: child, backend: backend)
                    }
                } label: {
                    rowLabel
                }
                .disabled(item?.isEnabled == false)
            } else {
                // Emitted children without a toggle handler still render,
                // statically expanded under the label row.
                VStack(alignment: .leading, spacing: 0) {
                    rowLabel
                    ForEach(children) { child in
                        LUITreeOutlineRow(element: child, backend: backend)
                    }
                }
            }
        } else {
            LUIAnyNodeView(nodeID: element.id, backend: backend).equatable()
        }
    }

    @ViewBuilder
    private var rowLabel: some View {
        if let item {
            if item.kind == .listItem {
                LUIListItemView(
                    model: item,
                    backend: backend,
                    isNativeListRow: true,
                    suppressesPrimaryAction: item.supportsToggle
                )
                .modifier(LUIAppearModifier(model: item, backend: backend))
                .modifier(LUIContextMenuModifier(model: item, backend: backend))
            } else {
                LUINodeView(model: item, backend: backend)
            }
        }
    }

    private var expansion: Binding<Bool> {
        Binding(
            get: { item?.isExpanded == true },
            set: { expanded in
                guard let item, expanded != (item.isExpanded == true) else { return }
                try? backend.performTreeTap(node: item.id)
            }
        )
    }
}
#endif

private struct LUITreeItemModifier: ViewModifier {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    let context: LUITreeContext?

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(macOS)
        if model.isTreeItem, let context {
            content
                .focusable(model.isEnabled)
                .focused(context.focus, equals: model.id)
                .focusEffectDisabled()
                .onKeyPress(.upArrow) { handle(.up, context: context) }
                .onKeyPress(.downArrow) { handle(.down, context: context) }
                .onKeyPress(.leftArrow) { handle(.left, context: context) }
                .onKeyPress(.rightArrow) { handle(.right, context: context) }
                .accessibilityAddTraits(model.isSelected ? .isSelected : [])
                .accessibilityValue(Text(accessibilityValue))
        } else {
            content
        }
        #else
        if model.isTreeItem {
            content
                .accessibilityAddTraits(model.isSelected ? .isSelected : [])
                .accessibilityValue(Text(accessibilityValue))
        } else {
            content
        }
        #endif
    }

    private var accessibilityValue: String {
        switch model.isExpanded {
        case true: "expanded"
        case false: "collapsed"
        case nil: ""
        }
    }

    private func handle(_ key: LUITreeKey, context: LUITreeContext) -> KeyPress.Result {
        guard let target = try? backend.performTreeKey(
            tree: context.treeID,
            node: model.id,
            key: key
        ) else { return .ignored }
        context.focus.wrappedValue = target
        return .handled
    }
}

private struct LUIAccordionView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        if model.supportsToggle {
            DisclosureGroup(
                isExpanded: Binding(
                    get: { model.isSelected },
                    set: { try? backend.performToggle(node: model.id, checked: $0) }
                )
            ) {
                accordionChildren
            } label: {
                Text(verbatim: model.text)
            }
        } else {
            VStack(alignment: .leading) {
                Text(verbatim: model.text)
                    .font(.headline)
                accordionChildren
            }
        }
    }

    private var accordionChildren: some View {
        ForEach(model.children, id: \.self) { childID in
            LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
        }
    }
}

private struct LUITableView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(model.children, id: \.self) { rowID in
                if let row = backend.model(id: rowID) {
                    LUITableRowView(
                        model: row,
                        backend: backend,
                        isLast: rowID == model.children.last,
                        cellGap: row.property(.gap)?.intValue
                            ?? model.property(.gap)?.intValue ?? 0
                    )
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct LUITableRowView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    let isLast: Bool
    let cellGap: Int

    var body: some View {
        GridRow {
            ForEach(model.children, id: \.self) { cellID in
                if let cell = backend.model(id: cellID) {
                    LUINodeView(model: cell, backend: backend)
                        .padding(.horizontal, CGFloat(cellGap) / 2)
                }
            }
        }
        .background(model.isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
        .modifier(LUIHoverEventsModifier(model: model, backend: backend))
        .overlay(alignment: .bottom) {
            if !isLast {
                Divider()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(model.isSelected ? .isSelected : [])
    }
}

private struct LUITableCellView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        Group {
            if model.supportsPress {
                Button {
                    try? backend.performPress(node: model.id)
                } label: {
                    label
                }
                .buttonStyle(.plain)
            } else {
                label
            }
        }
        .frame(maxWidth: cellMaxWidth, alignment: frameAlignment)
    }

    private var label: some View {
        Text(verbatim: model.text)
            .font(font)
            .multilineTextAlignment(textAlignment)
            .frame(maxWidth: .infinity, alignment: frameAlignment)
            .contentShape(Rectangle())
            .padding(.vertical, 10)
    }

    private var cellMaxWidth: CGFloat? {
        model.derived.grow > 0 ? .infinity : nil
    }

    private var frameAlignment: Alignment {
        switch model.property(.textAlignment)?.stringValue {
        case "center": .center
        case "end": .trailing
        default: .leading
        }
    }

    private var textAlignment: TextAlignment {
        switch model.property(.textAlignment)?.stringValue {
        case "center": .center
        case "end": .trailing
        default: .leading
        }
    }

    private var font: Font {
        switch model.property(.size)?.stringValue {
        case "sm": .caption
        case "lg": .title3
        case "heading": .title
        case "display": .largeTitle
        default: .body
        }
    }
}

private struct LUIStackView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.layoutDirection) private var layoutDirection

    @ViewBuilder
    var body: some View {
        if hasComboboxTrigger {
            LUIAnchoredComboboxMenuHost(model: anchoredMenu, backend: backend) {
                triggerContent(excludingMenu: anchoredMenu?.id)
            }
        } else if hasSelectTrigger || anchoredMenu != nil {
            LUIAnchoredMenuHost(host: model, backend: backend) {
                triggerContent(excludingMenu: anchoredMenu?.id)
            }
        } else {
            triggerContent(excludingMenu: nil)
        }
    }

    private var anchoredMenu: LUINodeModel? {
        model.childData.anchoredMenuID.flatMap { backend.model(id: $0) }
    }

    private var anchoredTooltip: LUINodeModel? {
        model.childData.anchoredTooltipID.flatMap { backend.model(id: $0) }
    }

    private var hasComboboxTrigger: Bool {
        model.childData.hasComboboxChild
    }

    private var hasSelectTrigger: Bool {
        model.childData.hasSelectChild
    }

    @ViewBuilder
    private func triggerContent(excludingMenu menuID: Int?) -> some View {
        if let tooltip = anchoredTooltip {
            LUITooltipHost(model: tooltip, session: backend.tooltipSession) {
                stackChildren(excluding: [menuID, tooltip.id].compactMap { $0 })
            }
        } else {
            stackChildren(excluding: menuID.map { [$0] } ?? [])
        }
    }

    @ViewBuilder
    private func stackChildren(excluding excludedIDs: [Int]) -> some View {
        if model.kind == .card || model.kind == .panel {
            LUIColumnView(model: model, backend: backend, excludedIDs: excludedIDs)
        } else {
            let childIDs = model.flowChildren.filter { !excludedIDs.contains($0) }
            let hasPositionedChildren = childIDs.contains {
                model.childData.layout[$0]?.derived.absoluteInsets != nil
            }
            // AnyLayout preserves control identity as positioned children appear.
            let layout = hasPositionedChildren
                ? AnyLayout(LUIPositionedStackLayout(direction: layoutDirection))
                : AnyLayout(ZStackLayout())
            layout {
                ForEach(childIDs, id: \.self) { childID in
                    let insets = model.childData.layout[childID]?.derived.absoluteInsets
                    LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                        .environment(\.luiPositionedChildID, insets == nil ? nil : childID)
                        .layoutValue(key: LUIAbsoluteInsetsKey.self, value: insets)
                }
            }
        }
    }
}

/// Pins every child after the first to a screen edge via `.safeAreaInset`
/// while the first child fills the view and scrolls beneath. The node's
/// surface props style the pinned region (the container bypasses the surface
/// modifier), so e.g. background "bar" gives a material chrome bar.
private struct LUIEdgeInsetView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    private var edgeName: String {
        model.property(.edge)?.stringValue ?? "top"
    }

    private var isSideEdge: Bool {
        edgeName == "leading" || edgeName == "trailing"
    }

    private var isVisible: Bool {
        model.property(.visible)?.boolValue ?? true
    }

    private var spacing: CGFloat {
        CGFloat(model.property(.gap)?.intValue ?? 0)
    }

    var body: some View {
        Group {
            if isSideEdge {
                content
                    .safeAreaInset(
                        edge: edgeName == "trailing"
                            ? HorizontalEdge.trailing : .leading,
                        spacing: spacing
                    ) {
                        pinnedRegion
                    }
            } else if edgeName == "bottom" {
                #if os(iOS)
                if #available(iOS 26.0, *) {
                    content
                        .safeAreaBar(edge: .bottom, spacing: spacing) {
                            pinnedRegion
                        }
                        .scrollEdgeEffectStyle(.soft, for: .bottom)
                } else {
                    content
                        .safeAreaInset(edge: .bottom, spacing: spacing) {
                            pinnedRegion
                        }
                }
                #else
                if #available(macOS 26.0, *) {
                    content
                        .safeAreaBar(edge: .bottom, spacing: spacing) {
                            pinnedRegion
                        }
                        .scrollEdgeEffectStyle(.soft, for: .bottom)
                } else {
                    content
                        .safeAreaInset(edge: .bottom, spacing: spacing) {
                            pinnedRegion
                        }
                }
                #endif
            } else {
                #if os(iOS)
                if #available(iOS 26.0, *) {
                    content
                        .safeAreaBar(edge: .top, spacing: spacing) {
                            pinnedRegion
                        }
                        .scrollEdgeEffectStyle(.soft, for: .top)
                } else {
                    content
                        .safeAreaInset(edge: .top, spacing: spacing) {
                            pinnedRegion
                        }
                }
                #else
                if #available(macOS 26.0, *) {
                    content
                        .safeAreaBar(edge: .top, spacing: spacing) {
                            pinnedRegion
                        }
                        .scrollEdgeEffectStyle(.soft, for: .top)
                } else {
                    content
                        .safeAreaInset(edge: .top, spacing: spacing) {
                            pinnedRegion
                        }
                }
                #endif
            }
        }
        .animation(.default, value: isVisible)
    }

    @ViewBuilder
    private var content: some View {
        if let contentID = model.children.first {
            LUIAnyNodeView(nodeID: contentID, backend: backend).equatable()
        }
    }

    @ViewBuilder
    private var pinnedRegion: some View {
        // `visible` toggles the pinned region in place so the safe-area
        // insertion animates instead of snapping.
        if isVisible {
            if isSideEdge {
                HStack(spacing: 0) {
                    pinnedViews(Array(model.children.dropFirst()))
                }
                .frame(maxHeight: .infinity)
                // Hug along the edge: an expansive pinned child (e.g. overlay)
                // would otherwise eat the entire safe-area inset region.
                .fixedSize(horizontal: true, vertical: false)
                .modifier(LUISurfaceModifier(model: model, backend: backend))
            } else {
                VStack(spacing: 0) {
                    pinnedViews(Array(model.children.dropFirst()))
                }
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(LUISurfaceModifier(model: model, backend: backend))
            }
        }
    }

    private func pinnedViews(_ ids: [Int]) -> some View {
        ForEach(ids, id: \.self) { childID in
            LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
        }
    }
}

/// Renders the children after the first floating over the first child
/// (`base`) without affecting its layout. Each overlay child positions
/// itself by its own `alignment` property, falling back to the overlay's
/// `alignment` (default `.center`).
private struct LUIOverlayView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func animation(_ data: LUINodeDerived?) -> Animation? {
        guard !reduceMotion, let data, let easing = data.positionEasing else { return nil }
        switch easing {
        case "spring": return .spring(response: data.springResponse, dampingFraction: data.springDamping)
        case "linear": return .linear(duration: data.positionDuration)
        case "emphasized": return .timingCurve(0.2, 0, 0, 1, duration: data.positionDuration)
        default: return .easeInOut(duration: data.positionDuration)
        }
    }

    private func alignment(of childID: Int) -> Alignment {
        Self.alignment(
            model.childData.layout[childID]?.alignment
                ?? model.derived.alignment
        )
    }

    private static func alignment(_ name: String?) -> Alignment {
        switch name {
        case "top-leading": .topLeading
        case "top": .top
        case "top-trailing": .topTrailing
        case "leading": .leading
        case "trailing": .trailing
        case "bottom-leading": .bottomLeading
        case "bottom": .bottom
        case "bottom-trailing": .bottomTrailing
        default: .center
        }
    }

    var body: some View {
        let children = model.children
        let origins: [CGPoint?] = children.map { id in
            guard let child = model.childData.layout[id],
                  child.kind != .popover, child.kind != .dropdownMenu else { return nil }
            return child.derived.overlayOrigin
        }
        LUIOverlayLayout(hasBase: !children.isEmpty && origins[0] == nil) {
            ForEach(Array(children.enumerated()), id: \.element) { index, id in
                let data = model.childData.layout[id]?.derived
                LUIOverlayItem(origin: origins[index] ?? .zero, positioned: origins[index] != nil,
                               clamp: data?.clampToOverlay ?? false) {
                    LUIAnyNodeView(nodeID: id, backend: backend).equatable()
                        .frame(maxWidth: index != 0 && origins[index] == nil ? .infinity : nil,
                               maxHeight: index != 0 && origins[index] == nil ? .infinity : nil,
                               alignment: alignment(of: id))
                }
                .animation(animation(data), value: origins[index])
                .zIndex(Double(data?.layer ?? data?.zIndex ?? 0))
            }
        }
    }
}

private struct LUIOverlayLayout: Layout {
    let hasBase: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let base = subviews.first, hasBase else { return proposal.replacingUnspecifiedDimensions(by: .zero) }
        let baseSize = base.sizeThatFits(proposal)
        // An explicitly sized overlay must keep its authored size: shrinking
        // to a smaller base here would center the layout inside the frame and
        // shift the positioning origin for clamped children.
        return CGSize(width: max(baseSize.width, proposal.width ?? 0),
                      height: max(baseSize.height, proposal.height ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            view.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
        }
    }
}

private struct LUIOverlayItem: Layout {
    var origin: CGPoint
    let positioned: Bool
    let clamp: Bool
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(origin.x, origin.y) }
        set { origin = .init(x: newValue.first, y: newValue.second) }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        positioned ? proposal.replacingUnspecifiedDimensions(by: .zero) : subviews[0].sizeThatFits(proposal)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let offered: ProposedViewSize = positioned ? .unspecified : ProposedViewSize(bounds.size)
        var p = origin
        if positioned && clamp {
            let size = subviews[0].sizeThatFits(offered)
            p.x = max(0, min(p.x, bounds.width - size.width))
            p.y = max(0, min(p.y, bounds.height - size.height))
        }
        subviews[0].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), anchor: .topLeading, proposal: offered)
    }
}

/// Renders the first child that fits along `orientation`
/// (`ViewThatFits(in:)`; default horizontal).
private struct LUIViewThatFitsView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    private var axis: Axis.Set {
        model.property(.orientation)?.stringValue == "vertical"
            ? .vertical
            : .horizontal
    }

    var body: some View {
        ViewThatFits(in: axis) {
            ForEach(model.children, id: \.self) { childID in
                LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
            }
        }
    }
}

private struct LUIAnchoredComboboxMenuHost<Content: View>: View {
    let model: LUINodeModel?
    let backend: LUIAppleBackend
    let content: Content

    @State private var isPresented = false

    init(
        model: LUINodeModel?,
        backend: LUIAppleBackend,
        @ViewBuilder content: () -> Content
    ) {
        self.model = model
        self.backend = backend
        self.content = content()
    }

    var body: some View {
        #if os(iOS)
        if LUIMenuPresentationPolicy.usesAnchoredPopover(
            styleClass: model?.derived.styleClass,
            model: model,
            backend: backend
        ) {
            anchoredLayout
        } else {
            content
                .confirmationDialog(
                    dialogTitle,
                    isPresented: presentationBinding,
                    titleVisibility: dialogTitleVisibility
                ) {
                    if let model {
                        LUINativeMenuActions(model: model, backend: backend)
                    }
                }
                .onChange(of: model?.revision, initial: true) { _, _ in
                    isPresented = model != nil
                }
                .modifier(LUIVirtualPopupOwnership(presented: isPresented))
        }
        #else
        anchoredLayout
        #endif
    }

    private var anchoredLayout: some View {
        LUIAnchoredComboboxMenuLayout(
            anchor: model?.property(.anchor)?.stringValue ?? "below",
            alignment: model?.property(.anchorAlignment)?.stringValue ?? "start",
            offset: CGFloat(model?.property(.anchorOffset)?.doubleValue ?? 0)
        ) {
            content
            if let model {
                LUIDropdownMenuView(model: model, backend: backend)
                    .zIndex(1)
            }
        }
        .zIndex(model == nil ? 0 : 1)
        .modifier(LUIVirtualPopupOwnership(presented: model != nil))
    }

    #if os(iOS)
    private var presentationBinding: Binding<Bool> {
        Binding(
            get: { isPresented },
            set: { presented in
                isPresented = presented
                if !presented, let model {
                    try? backend.performDismiss(node: model.id)
                }
            }
        )
    }

    private var dialogTitle: Text {
        Text(verbatim: model?.property(.accessibilityLabel)?.stringValue ?? "")
    }

    private var dialogTitleVisibility: Visibility {
        model?.property(.accessibilityLabel)?.stringValue?.isEmpty == false
            ? .automatic
            : .hidden
    }
    #endif
}

private struct LUIAnchoredComboboxMenuLayout: Layout {
    let anchor: String
    let alignment: String
    let offset: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let trigger = subviews.first else { return }
        let triggerSize = trigger.sizeThatFits(proposal)
        trigger.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(triggerSize)
        )
        guard subviews.count == 2 else { return }

        let menu = subviews[1]
        let menuProposal = ProposedViewSize(
            width: alignment == "stretch" ? triggerSize.width : nil,
            height: nil
        )
        let menuSize = menu.sizeThatFits(menuProposal)
        menu.place(
            at: menuOrigin(
                bounds: bounds,
                triggerSize: triggerSize,
                menuSize: menuSize
            ),
            anchor: .topLeading,
            proposal: menuProposal
        )
    }

    private func menuOrigin(
        bounds: CGRect,
        triggerSize: CGSize,
        menuSize: CGSize
    ) -> CGPoint {
        switch anchor {
        case "above":
            return CGPoint(
                x: horizontalOrigin(bounds: bounds, menuWidth: menuSize.width),
                y: bounds.minY - menuSize.height - offset
            )
        case "left":
            return CGPoint(
                x: bounds.minX - menuSize.width - offset,
                y: verticalOrigin(bounds: bounds, menuHeight: menuSize.height)
            )
        case "right":
            return CGPoint(
                x: bounds.minX + triggerSize.width + offset,
                y: verticalOrigin(bounds: bounds, menuHeight: menuSize.height)
            )
        default:
            return CGPoint(
                x: horizontalOrigin(bounds: bounds, menuWidth: menuSize.width),
                y: bounds.minY + triggerSize.height + offset
            )
        }
    }

    private func horizontalOrigin(bounds: CGRect, menuWidth: CGFloat) -> CGFloat {
        switch alignment {
        case "center": bounds.midX - menuWidth / 2
        case "end": bounds.maxX - menuWidth
        default: bounds.minX
        }
    }

    private func verticalOrigin(bounds: CGRect, menuHeight: CGFloat) -> CGFloat {
        switch alignment {
        case "center": bounds.midY - menuHeight / 2
        case "end": bounds.maxY - menuHeight
        default: bounds.minY
        }
    }
}

private struct LUIAnchoredMenuHost<Content: View>: View {
    let host: LUINodeModel
    let backend: LUIAppleBackend
    let content: Content

    private var model: LUINodeModel? { backend.anchoredMenuPresentation(host: host)?.menu }

    init(
        host: LUINodeModel,
        backend: LUIAppleBackend,
        @ViewBuilder content: () -> Content
    ) {
        self.host = host
        self.backend = backend
        self.content = content()
    }

    var body: some View {
        let lease = backend.anchoredMenuPresentation(host: host)
        let model = lease?.menu
        Group {
        #if os(iOS)
        if lease?.candidate.mode == .popover {
            content
                .popover(
                    isPresented: presentationBinding(lease),
                    attachmentAnchor: .point(attachmentPoint),
                    arrowEdge: arrowEdge
                ) {
                    if let model {
                        LUIDropdownMenuView(
                            model: model,
                            backend: backend,
                            isPresented: true,
                            closeHostedMenu: { if let lease { backend.dismissAnchoredMenu(lease) } }
                        )
                        .padding(arrowEdgeOffset)
                        .presentationCompactAdaptation(.popover)
                    }
                }
        } else {
            content
                .confirmationDialog(
                    dialogTitle,
                    isPresented: presentationBinding(lease),
                    titleVisibility: dialogTitleVisibility
                ) {
                    if let model {
                        LUINativeMenuActions(model: model, backend: backend)
                    }
                }
        }
        #else
        content.background {
            if let lease {
                LUIAppKitPopover(
                    presentationID: AnyHashable(lease.id),
                    isPresented: presentationBinding(lease),
                    attachment: .point(attachmentPoint),
                    arrowEdge: arrowEdge,
                    content: LUIDropdownMenuView(
                        model: lease.menu, backend: backend, isPresented: true,
                        closeHostedMenu: { backend.dismissAnchoredMenu(lease) }
                    ).padding(arrowEdgeOffset)
                )
            }
        }
        #endif
        }
        .background {
            LUIAnchoredMenuAttachmentProbe(host: host, backend: backend)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
        .modifier(LUIVirtualPopupOwnership(presented: lease != nil))
    }

    private var arrowEdgeOffset: EdgeInsets {
        let offset = CGFloat(model?.property(.anchorOffset)?.doubleValue ?? 0)
        return switch arrowEdge {
        case .top: EdgeInsets(top: offset, leading: 0, bottom: 0, trailing: 0)
        case .bottom: EdgeInsets(top: 0, leading: 0, bottom: offset, trailing: 0)
        case .leading: EdgeInsets(top: 0, leading: offset, bottom: 0, trailing: 0)
        case .trailing: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: offset)
        }
    }

    private func presentationBinding(_ lease: LUIAnchoredMenuLease?) -> Binding<Bool> {
        Binding(
            get: {
                guard let lease else { return false }
                return backend.anchoredMenuPresentation(host: host)?.id == lease.id
            },
            set: { presented in
                if !presented, let lease {
                    backend.dismissAnchoredMenu(lease)
                }
            }
        )
    }

    #if os(iOS)
    private var dialogTitle: Text {
        Text(verbatim: model?.property(.accessibilityLabel)?.stringValue ?? "")
    }

    private var dialogTitleVisibility: Visibility {
        model?.property(.accessibilityLabel)?.stringValue?.isEmpty == false
            ? .automatic
            : .hidden
    }
    #endif

    private var attachmentPoint: UnitPoint {
        let alignment = model?.property(.anchorAlignment)?.stringValue ?? "start"
        switch model?.property(.anchor)?.stringValue ?? "below" {
        case "left":
            return UnitPoint(x: 0, y: verticalAlignment(alignment))
        case "right":
            return UnitPoint(x: 1, y: verticalAlignment(alignment))
        case "above":
            return UnitPoint(x: horizontalAlignment(alignment), y: 0)
        default:
            return UnitPoint(x: horizontalAlignment(alignment), y: 1)
        }
    }

    private var arrowEdge: Edge {
        switch model?.property(.anchor)?.stringValue ?? "below" {
        case "above": .bottom
        case "left": .trailing
        case "right": .leading
        default: .top
        }
    }

    private func horizontalAlignment(_ alignment: String) -> CGFloat {
        switch alignment {
        case "center", "stretch": 0.5
        case "end": 1
        default: 0
        }
    }

    private func verticalAlignment(_ alignment: String) -> CGFloat {
        switch alignment {
        case "center", "stretch": 0.5
        case "end": 1
        default: 0
        }
    }
}

private struct LUITooltipLabel: View {
    let model: LUINodeModel

    var body: some View {
        Text(verbatim: model.text)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(.primary)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            .shadow(radius: 4, y: 2)
    }
}

private struct LUITooltipHost<Content: View>: View {
    let model: LUINodeModel
    let session: LUITooltipSession
    let content: Content

    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isFocused: Bool
    @State private var isPresented = false
    @State private var isHovered = false
    @State private var revealTask: Task<Void, Never>?
    @State private var intent: LUITooltipIntent

    init(
        model: LUINodeModel,
        session: LUITooltipSession,
        @ViewBuilder content: () -> Content
    ) {
        self.model = model
        self.session = session
        self.content = content()
        _intent = State(initialValue: LUITooltipIntent(session: session))
    }

    var body: some View {
        let _ = model.revision
        content
            .focused($isFocused)
            .onHover(perform: hoverChanged)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.5)
                    .exclusively(before: TapGesture())
                    .onEnded { gesture in
                        switch gesture {
                        case .first:
                            cancelReveal()
                            intent.longPress()
                            syncPresentation()
                        case .second:
                            dismissForPress()
                        }
                    }
            )
            .onChange(of: isFocused) { _, focused in
                cancelReveal()
                if focused {
                    intent.focusEntered()
                } else {
                    intent.focusLeft()
                }
                syncPresentation()
            }
            .onChange(of: delay) {
                if isHovered { hoverChanged(true) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    cancelReveal()
                    intent.viewBlurred()
                    syncPresentation()
                }
            }
            .onKeyPress(.escape) {
                cancelReveal()
                intent.escape()
                syncPresentation()
                return .handled
            }
            .popover(
                isPresented: Binding(
                    get: { isPresented },
                    set: { presented in
                        isPresented = presented
                        if !presented { intent.escape() }
                    }
                ),
                attachmentAnchor: .point(attachmentPoint),
                arrowEdge: arrowEdge
            ) {
                LUITooltipLabel(model: model)
                    .padding(arrowEdgeOffset)
                    .presentationCompactAdaptation(.popover)
            }
            .accessibilityHint(Text(model.text))
            .onDisappear {
                cancelReveal()
                intent.viewBlurred()
            }
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private var delay: Double {
        Double(model.property(.tooltipDelay)?.intValue ?? 600) / 1_000
    }

    private var attachmentPoint: UnitPoint {
        let alignment = model.property(.anchorAlignment)?.stringValue ?? "start"
        switch model.property(.anchor)?.stringValue ?? "below" {
        case "left":
            return UnitPoint(x: 0, y: Self.alignmentFraction(alignment))
        case "right":
            return UnitPoint(x: 1, y: Self.alignmentFraction(alignment))
        case "above":
            return UnitPoint(x: Self.alignmentFraction(alignment), y: 0)
        default:
            return UnitPoint(x: Self.alignmentFraction(alignment), y: 1)
        }
    }

    private static func alignmentFraction(_ alignment: String) -> CGFloat {
        switch alignment {
        case "end": 1
        case "center", "stretch": 0.5
        default: 0
        }
    }

    private var arrowEdge: Edge {
        switch model.property(.anchor)?.stringValue ?? "below" {
        case "above": .bottom
        case "left": .trailing
        case "right": .leading
        default: .top
        }
    }

    private var arrowEdgeOffset: EdgeInsets {
        let offset = CGFloat(model.property(.anchorOffset)?.doubleValue ?? 0)
        return switch arrowEdge {
        case .top: EdgeInsets(top: offset, leading: 0, bottom: 0, trailing: 0)
        case .bottom: EdgeInsets(top: 0, leading: 0, bottom: offset, trailing: 0)
        case .leading: EdgeInsets(top: 0, leading: offset, bottom: 0, trailing: 0)
        case .trailing: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: offset)
        }
    }

    private func hoverChanged(_ hovered: Bool) {
        isHovered = hovered
        cancelReveal()
        if hovered {
            let startedAt = now
            intent.pointerEntered(at: startedAt, delay: delay)
            syncPresentation()
            guard !intent.isPresented else { return }
            revealTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                intent.advance(to: startedAt + delay)
                syncPresentation()
            }
        } else {
            intent.pointerLeft(at: now)
            syncPresentation()
        }
    }

    private func dismissForPress() {
        cancelReveal()
        intent.press()
        syncPresentation()
    }

    private func cancelReveal() {
        revealTask?.cancel()
        revealTask = nil
    }

    private func syncPresentation() {
        isPresented = intent.isPresented
    }
}

private struct LUIModalPresentationStyle: ViewModifier {
    let model: LUINodeModel

    @ViewBuilder
    func body(content: Content) -> some View {
        let withDetents = content
            .presentationDetents(
                LUIModalPresentationPolicy.detents(for: model)
            )
            .presentationDragIndicator(
                LUIModalPresentationPolicy.showsDragIndicator(styleClass: model.derived.styleClass)
                    ? .visible
                    : .automatic
            )
            .interactiveDismissDisabled(
                LUIModalPresentationPolicy.interactiveDismissDisabled(for: model)
            )
        if #available(iOS 18.0, macOS 15.0, *) {
            // `sizing` is a best-effort prop: absent or unrecognized values
            // keep the platform default.
            switch LUIModalPresentationPolicy.sizing(for: model) {
            case .form:
                withDetents.presentationSizing(.form)
            case .fitted:
                withDetents.presentationSizing(.fitted)
            case .page:
                withDetents.presentationSizing(.page)
            case nil:
                withDetents
            }
        } else {
            withDetents
        }
    }
}

/// `sizing` prop values for `sheet`, mirroring `PresentationSizing` cases.
enum LUISheetSizing: Equatable {
    case form
    case fitted
    case page
}

@MainActor
enum LUIModalPresentationPolicy {
    static func showsDragIndicator(styleClass: String?) -> Bool {
        styleClass?.split(separator: " ").contains("drag-indicator") == true
    }

    /// `detents` is a comma-separated list of `medium`, `large`, or a
    /// fractional height in (0, 1]. Unknown tokens are ignored; an absent or
    /// fully-unrecognized value falls back to the default `.large` detent.
    static func detents(for model: LUINodeModel) -> Set<PresentationDetent> {
        guard let raw = model.property(.detents)?.stringValue else {
            return [.large]
        }
        let parsed = raw.split(separator: ",").compactMap(detent)
        return parsed.isEmpty ? [.large] : Set(parsed)
    }

    private static func detent(_ token: Substring) -> PresentationDetent? {
        let trimmed = token.trimmingCharacters(in: .whitespaces)
        switch trimmed {
        case "medium": return .medium
        case "large": return .large
        default:
            guard let fraction = Double(trimmed),
                  fraction > 0, fraction <= 1 else { return nil }
            return .fraction(CGFloat(fraction))
        }
    }

    static func interactiveDismissDisabled(for model: LUINodeModel) -> Bool {
        model.property(.interactiveDismissDisabled)?.boolValue == true
    }

    static func sizing(for model: LUINodeModel) -> LUISheetSizing? {
        switch model.property(.sizing)?.stringValue {
        case "form": return .form
        case "fitted": return .fitted
        case "page": return .page
        default: return nil
        }
    }
}

private struct LUIModalSurfaceContent: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.luiSemanticColors) private var semanticColors
    @Environment(\.luiStyleVariables) private var styleVariables
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        surfaceContent
            .environment(\.luiSemanticColors, effectiveSemanticColors)
            .preferredColorScheme(effectiveColorScheme)
            .modifier(LUIModalPresentationStyle(model: model))
            .presentationBackground(modalBackground)
            .modifier(LUIDialogPresentationModifier(
                anchorID: model.id,
                backend: backend,
                parentSheetID: model.id
            ))
            .sheet(item: Binding(
            get: { backend.modalPresentation.nestedSheets[model.id] },
            set: { value in
                if value == nil,
                   let dismissed = backend.modalPresentation.nestedSheets.removeValue(forKey: model.id) {
                    try? backend.performDismiss(node: dismissed.id)
                }
            }
        )) { presentation in
            LUIModalSurfaceContent(model: presentation.model, backend: backend)
                .luiSheetScope(
                    semanticColors: effectiveSemanticColors,
                    colorScheme: effectiveColorScheme,
                    styleVariables: styleVariables
                )
        }
    }

    /// Modal content renders outside the node tree, so `theme` props on its
    /// ancestors never reach it through the environment — walk the chain and
    /// apply each ancestor's commit-decoded tokens the same way
    /// `LUIThemeScopeModifier` does (outermost-first, inner wins).
    private var themeAncestors: [LUINodeModel] {
        var ancestors: [LUINodeModel] = []
        var cursor = model.parent
        while let parentID = cursor {
            if let parent = backend.model(id: parentID) {
                ancestors.append(parent)
                cursor = parent.parent
            } else {
                cursor = backend.extensionModel(id: parentID)?.parent
            }
        }
        return ancestors.reversed()
    }

    private var effectiveColorScheme: ColorScheme {
        themeAncestors.reduce(colorScheme) { $1.derived.themeScope.scheme ?? $0 }
    }

    private var effectiveSemanticColors: [String: Color] {
        var colors = semanticColors
        var scheme = colorScheme
        for ancestor in themeAncestors {
            scheme = ancestor.derived.themeScope.scheme ?? scheme
            colors.merge(
                ancestor.derived.themeScope.colors(dark: scheme == .dark)
            ) { _, new in new }
        }
        return colors
    }

    @ViewBuilder
    private var surfaceContent: some View {
        let _ = model.revision
        if LUINavigationFormSheetPolicy.isNavigationForm(
            model.derived.styleClass
        ) || LUINavigationFormSheetPolicy.isNavigationScroll(
            model.derived.styleClass
        ) || LUINavigationFormSheetPolicy.isNavigationList(
            model.derived.styleClass
        ) || LUINavigationFormSheetPolicy.isNavigationContent(
            model.derived.styleClass
        ) {
            NavigationStack {
                #if os(macOS)
                VStack(spacing: 0) {
                    LUINavigationFormHeader(
                        model: model,
                        toolbarID: navigationToolbarID,
                        backend: backend
                    )
                    navigationContent
                        .environment(\.luiNavigationFormOwnsTitle, true)
                        .background(modalBackground)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                #else
                navigationContent
                .background(modalBackground)
                .navigationTitle(model.text)
                .modifier(LUINavigationFormTitleStyle(
                    styleClass: model.derived.styleClass
                ))
                .toolbar {
                    LUINavigationFormToolbar(
                        toolbarID: navigationToolbarID,
                        backend: backend
                    )
                }
                #endif
            }
            .background(modalBackground.ignoresSafeArea())
            .frame(width: surfaceWidth, height: surfaceHeight)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                Text(verbatim: model.text)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                ZStack {
                    ForEach(model.children, id: \.self) { childID in
                        LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(CGFloat(model.property(.padding)?.intValue ?? 24))
            .frame(width: surfaceWidth, height: surfaceHeight)
        }
    }

    private var modalBackground: Color {
        if LUIModalBackgroundPolicy.usesGroupedSystemBackground(
            styleClass: model.derived.styleClass
        ) {
            return effectiveSemanticColors["background"] ?? modalGroupedSystemBackground
        }
        return LUIModalBackgroundPolicy.color(
            semanticColors: effectiveSemanticColors,
            systemBackground: modalSystemBackground
        )
    }

    private var modalGroupedSystemBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #elseif os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color.clear
        #endif
    }

    private var modalSystemBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemBackground)
        #elseif os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color.clear
        #endif
    }

    private var navigationFormContentID: Int? {
        model.children.first { backend.model(id: $0)?.kind != .toolbar }
    }

    private var navigationToolbarID: Int? {
        model.children.first { backend.model(id: $0)?.kind == .toolbar }
    }

    @ViewBuilder
    private var navigationContent: some View {
        if LUINavigationFormSheetPolicy.isNavigationScroll(
            model.derived.styleClass
        ) {
            ScrollView {
                if let contentID = navigationFormContentID {
                    LUIAnyNodeView(nodeID: contentID, backend: backend).equatable()
                }
            }
            .accessibilityIdentifier(navigationFormAccessibilityIdentifier)
        } else if LUINavigationFormSheetPolicy.isNavigationList(
            model.derived.styleClass
        ) || LUINavigationFormSheetPolicy.isNavigationContent(
            model.derived.styleClass
        ) {
            if let contentID = navigationFormContentID {
                LUIAnyNodeView(nodeID: contentID, backend: backend).equatable()
            }
        } else {
            Form {
                LUINavigationFormRows(
                    contentID: navigationFormContentID,
                    backend: backend,
                    excludedChildIDs: formSearchableField.map { [$0.id] } ?? [],
                    semanticColors: effectiveSemanticColors
                )
            }
            .scrollContentBackground(
                effectiveSemanticColors["surface"] == nil
                    && effectiveSemanticColors["background"] == nil
                    ? LUIListSurfacePolicy.scrollContentBackground : .hidden
            )
            .background(modalBackground)
            .accessibilityIdentifier(navigationFormAccessibilityIdentifier)
            #if os(iOS)
            .modifier(LUISearchableNodeModifier(
                model: formSearchableField,
                backend: backend
            ))
            #endif
        }
    }

    private var formSearchableField: LUINodeModel? {
        guard let contentID = navigationFormContentID,
              let content = backend.model(id: contentID),
              LUINavigationFormSheetPolicy.isForm(
                  content.derived.styleClass
              ),
              let fieldID = LUISearchFieldPlacementPolicy.searchableChildID(
                  of: content,
                  backend: backend
              )
        else { return nil }
        return backend.model(id: fieldID)
    }

    private var navigationFormAccessibilityIdentifier: String {
        guard let contentID = navigationFormContentID,
              let content = backend.model(id: contentID) else {
            return ""
        }
        return content.property(.accessibilityIdentifier)?.stringValue ?? ""
    }

    private var surfaceWidth: CGFloat? {
        model.kind == .sheet
            ? model.property(.width).map { CGFloat($0.intValue ?? 0) }
            : nil
    }

    private var surfaceHeight: CGFloat? {
        model.kind == .sheet
            ? model.property(.height).map { CGFloat($0.intValue ?? 0) }
            : nil
    }
}

private struct LUINavigationFormRows: View {
    let contentID: Int?
    let backend: LUIAppleBackend
    var excludedChildIDs: [Int] = []
    /// Modal content renders outside the node tree, so the ambient
    /// `luiSemanticColors` environment is empty here — the sheet passes the
    /// ancestor-resolved palette down explicitly (same dict that drives
    /// `modalBackground`). Applied per row because `listRowBackground` on the
    /// `Form` container does not reach `Section` children on iOS 26 sheets.
    var semanticColors: [String: Color] = [:]

    @ViewBuilder
    var body: some View {
        if let contentID, let content = backend.model(id: contentID) {
            if LUINavigationFormSheetPolicy.isForm(
                content.derived.styleClass
            ) {
                ForEach(sections(for: content)) { section in
                    if let headerID = section.headerID,
                       let header = backend.model(id: headerID),
                       let footerID = section.footerID,
                       let footer = backend.model(id: footerID) {
                        Section {
                            rows(section.childIDs)
                        } header: {
                            sectionSlot(header)
                        } footer: {
                            sectionSlot(footer)
                        }
                    } else if let headerID = section.headerID,
                              let header = backend.model(id: headerID) {
                        Section {
                            rows(section.childIDs)
                        } header: {
                            sectionSlot(header)
                        }
                    } else if let footerID = section.footerID,
                              let footer = backend.model(id: footerID) {
                        Section {
                            rows(section.childIDs)
                        } footer: {
                            sectionSlot(footer)
                        }
                    } else {
                        Section {
                            rows(section.childIDs)
                        }
                    }
                }
            } else {
                LUIAnyNodeView(nodeID: contentID, backend: backend).equatable()
            }
        }
    }

    @ViewBuilder
    private func rows(_ childIDs: [Int]) -> some View {
        ForEach(childIDs.filter { !excludedChildIDs.contains($0) }, id: \.self) { childID in
            if let child = backend.model(id: childID), child.kind == .listItem {
                LUIListItemView(model: child, backend: backend, isNativeListRow: true)
                    .environment(\.luiIsNativeFormRow, true)
                    .modifier(LUINavigationFormRowSurfaceModifier(
                        semanticColors: semanticColors
                    ))
            } else {
                LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                    .environment(\.luiIsNativeFormRow, true)
                    .modifier(LUINavigationFormRowSurfaceModifier(
                        semanticColors: semanticColors
                    ))
            }
        }
    }

    @ViewBuilder
    private func sectionSlot(_ model: LUINodeModel) -> some View {
        if model.kind == .listSectionHeader || model.kind == .listSectionFooter {
            LUIAnyNodeView(nodeID: model.id, backend: backend).equatable()
        } else {
            Text(verbatim: model.text)
        }
    }

    private func sections(for content: LUINodeModel) -> [LUIListSection] {
        let sectionContent: LUINodeModel
        if content.children.count == 1,
           let childID = content.children.first,
           let child = backend.model(id: childID), child.kind == .list,
           !child.supportsAppear, !child.supportsPointer, !child.tracksVisibleRange {
            sectionContent = child
        } else {
            sectionContent = content
        }
        return LUIListSectionPolicy.explicitSections(
            childIDs: sectionContent.children,
            model: { backend.model(id: $0) },
            isHeading: { childID in
                backend.model(id: childID)?.kind == .heading
            },
            isFooter: { _ in false }
        ).map { section in
            let headerText = section.headerID.flatMap { backend.model(id: $0)?.text }
            return LUIListSection(
                nodeID: section.nodeID,
                headerID: section.nodeID != nil ? section.headerID
                    : LUINavigationFormSectionPolicy.visibleHeaderID(
                    section.headerID,
                    text: headerText
                ),
                childIDs: section.childIDs,
                footerID: section.footerID
            )
        }
    }
}

enum LUINavigationFormSectionPolicy {
    static func visibleHeaderID(_ headerID: Int?, text: String?) -> Int? {
        text?.isEmpty == true ? nil : headerID
    }
}

#if os(macOS)
private struct LUINavigationFormHeader: View {
    let model: LUINodeModel
    let toolbarID: Int?
    let backend: LUIAppleBackend
    @Environment(\.luiSemanticColors) private var semanticColors

    var body: some View {
        let _ = model.revision
        let _ = model.subtreeStamp
        let navigation = activeNavigation()
        let title = navigation?.title ?? model.text
        return ZStack {
            HStack {
                if let navigation, navigation.canGoBack {
                    automaticBackAction(stackID: navigation.stackID)
                }
                if let actionID = actionID(for: .cancellation) {
                    capsuleAction(actionID)
                }
                Spacer()
                if let actionID = actionID(for: .confirmation) {
                    capsuleAction(actionID)
                }
            }
            .padding(.horizontal, 11.78)
            Text(verbatim: title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(height: 48.28)
        .offset(y: 1)
    }


    private var navigationAccent: Color {
        semanticColors["accent"] ?? semanticColors["primary"] ?? .accentColor
    }

    private struct ActiveNavigation {
        let stackID: Int
        let title: String?
        let canGoBack: Bool
    }

    private func activeNavigation() -> ActiveNavigation? {
        var visited: Set<Int> = []
        return activeNavigation(in: model.id, visited: &visited, depth: 0)
    }

    private func activeNavigation(in nodeID: Int, visited: inout Set<Int>, depth: Int) -> ActiveNavigation? {
        guard depth < 64, !visited.contains(nodeID) else { return nil }
        visited.insert(nodeID)
        if let extensionNode = backend.extensionModel(id: nodeID) {
            if extensionNode.identifier == "navigation-stack" {
                let entries = (extensionNode.properties["path"]?.stringValue ?? "")
                    .split(separator: ",").map(String.init)
                let top = entries.last ?? "root"
                let pageID = extensionNode.children.first(where: { childID in
                    guard let page = backend.extensionModel(id: childID),
                          page.identifier == "navigation-page"
                    else { return false }
                    return page.properties["entry-id"]?.stringValue == top
                })
                let title = pageID.flatMap {
                    backend.extensionModel(id: $0)?.properties["title"]?.stringValue
                }.flatMap { $0.isEmpty ? nil : $0 }
                return ActiveNavigation(
                    stackID: nodeID,
                    title: title,
                    canGoBack: !entries.isEmpty
                )
            }
            for childID in extensionNode.children {
                if let navigation = activeNavigation(in: childID, visited: &visited, depth: depth + 1) {
                    return navigation
                }
            }
        } else if let node = backend.model(id: nodeID) {
            for childID in node.children {
                if let navigation = activeNavigation(in: childID, visited: &visited, depth: depth + 1) {
                    return navigation
                }
            }
        }
        return nil
    }

    @ViewBuilder
    private func automaticBackAction(stackID: Int) -> some View {
        Button {
            backend.performNavigationBack(nodeID: stackID)
        } label: {
            let label = Image(systemName: "chevron.backward")
                .foregroundStyle(navigationAccent)
                .padding(.horizontal, 9.33)
                .padding(.vertical, 5.86)
            if #available(macOS 26.0, *) {
                label
                    .background(semanticColors["surface"] ?? Color.clear, in: Capsule())
                    .modifier(LUIToolbarMenuCapsule(enabled: true))
                    .contentShape(Capsule())
            } else {
                label
                    .background(.regularMaterial, in: Capsule())
                    .contentShape(Capsule())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(navigationAccent)
        .tint(navigationAccent)
        .accessibilityLabel("Back")
        .accessibilityIdentifier("BackButton")
    }

    @ViewBuilder
    private func capsuleAction(_ actionID: Int) -> some View {
        if let model = backend.model(id: actionID) {
            LUINavigationFormActionView(
                model: model,
                backend: backend,
                usesCapsule: true
            )
            .offset(
                x: LUINavigationFormSheetPolicy.usesNavigationBackIcon(model.derived.styleClass)
                    ? LUINavigationFormSheetPolicy.macNavigationBackLeadingOffset
                    : 0
            )
        }
    }

    private func actionID(for placement: LUINavigationFormActionPlacement) -> Int? {
        guard let toolbarID, let toolbar = backend.model(id: toolbarID) else { return nil }
        return toolbar.children.first { childID in
            LUINavigationFormSheetPolicy.actionPlacement(
                toolbar.childData.layout[childID]?.styleClass
            ) == placement
        }
    }
}
#endif

private struct LUINavigationFormToolbar: ToolbarContent {
    let toolbarID: Int?
    let backend: LUIAppleBackend

    @ToolbarContentBuilder
    var body: some ToolbarContent {
        if let cancellationActionID {
            ToolbarItem(placement: .cancellationAction) {
                actionView(cancellationActionID)
            }
        }
        if let confirmationActionID {
            ToolbarItem(placement: .confirmationAction) {
                actionView(confirmationActionID)
            }
        }
    }

    private var cancellationActionID: Int? {
        actionID(for: .cancellation)
    }

    private var confirmationActionID: Int? {
        actionID(for: .confirmation)
    }

    @ViewBuilder
    private func actionView(_ actionID: Int) -> some View {
        if let model = backend.model(id: actionID) {
            LUINavigationFormActionView(model: model, backend: backend)
        }
    }

    private func actionID(for placement: LUINavigationFormActionPlacement) -> Int? {
        guard let toolbarID, let toolbar = backend.model(id: toolbarID) else { return nil }
        return toolbar.children.first { childID in
            LUINavigationFormSheetPolicy.actionPlacement(
                toolbar.childData.layout[childID]?.styleClass
            ) == placement
        }
    }
}

private extension LUINodeKind {
    var isModalSurface: Bool {
        self == .dialog || self == .sheet
    }
}

#if os(macOS)
private enum LUIAppKitToolbarEntry: Equatable {
    case standard(NSToolbarItem.Identifier)
    case flexibleSpace
    case child(Int)
}

private func luiAppKitTintedImage(_ image: NSImage, color: NSColor) -> NSImage {
    guard let copy = image.copy() as? NSImage else { return image }
    copy.lockFocus()
    color.set()
    NSRect(origin: .zero, size: copy.size).fill(using: .sourceAtop)
    copy.unlockFocus()
    copy.isTemplate = false
    return copy
}

private final class LUIAppKitCircularToolbarButton: NSButton {
    override var intrinsicContentSize: NSSize {
        NSSize(width: 28, height: 28)
    }

    override func draw(_ dirtyRect: NSRect) {
        let diameter = min(bounds.width, bounds.height)
        let circle = NSRect(
            x: bounds.midX - diameter / 2,
            y: bounds.midY - diameter / 2,
            width: diameter,
            height: diameter
        )
        NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.18 : 0.12).setFill()
        NSBezierPath(ovalIn: circle).fill()

        guard let source = image else { return }
        let image = luiAppKitTintedImage(source, color: .labelColor)
        let longestSide = max(image.size.width, image.size.height)
        let scale = longestSide > 0 ? min(1, 15 / longestSide) : 1
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let rect = NSRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    }
}

@MainActor
private final class LUIAppKitToolbarButtonTarget: NSObject {
    weak var backend: LUIAppleBackend?
    let nodeID: Int

    init(backend: LUIAppleBackend, nodeID: Int) {
        self.backend = backend
        self.nodeID = nodeID
    }

    @objc func performAction() {
        guard let backend, let model = backend.model(id: nodeID), model.isEnabled else { return }
        if model.kind == .toggleButton {
            try? backend.performToggle(node: nodeID, checked: !model.isSelected)
        } else if model.kind == .toggle {
            try? backend.performToggle(node: nodeID, checked: !model.isChecked)
        } else {
            try? backend.performPress(node: nodeID)
        }
    }
}

@MainActor
private final class LUIAppKitToolbarAnchorView: NSView {
    weak var backend: LUIAppleBackend?
    var model: LUINodeModel?
    var placement = ""
    var stamp = 0

    override var intrinsicContentSize: NSSize { .zero }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            LUIAppKitToolbarCoordinator.register(self, in: window)
        } else {
            LUIAppKitToolbarCoordinator.unregister(self)
        }
    }

    func configure(model: LUINodeModel, backend: LUIAppleBackend, placement: String, stamp: Int) {
        self.model = model
        self.backend = backend
        self.placement = placement
        self.stamp = stamp
        if window != nil {
            LUIAppKitToolbarCoordinator.sync(self)
        }
    }
}

@MainActor
private final class LUIAppKitToolbarCoordinator: NSObject, NSToolbarDelegate {
    private struct Contribution {
        weak var view: LUIAppKitToolbarAnchorView?
        let order: Int
    }

    private static var coordinators: [ObjectIdentifier: LUIAppKitToolbarCoordinator] = [:]
    private static var nextOrder = 0

    private weak var window: NSWindow?
    private var contributions: [Int: Contribution] = [:]
    private var targets: [Int: LUIAppKitToolbarButtonTarget] = [:]
    private var structuralSignature = ""

    private init(window: NSWindow) {
        self.window = window
    }

    static func register(_ view: LUIAppKitToolbarAnchorView, in window: NSWindow) {
        guard let nodeID = view.model?.id else { return }
        let key = ObjectIdentifier(window)
        let coordinator = coordinators[key] ?? {
            let created = LUIAppKitToolbarCoordinator(window: window)
            coordinators[key] = created
            return created
        }()
        if coordinator.contributions[nodeID] == nil {
            nextOrder += 1
            coordinator.contributions[nodeID] = Contribution(view: view, order: nextOrder)
        } else {
            coordinator.contributions[nodeID] = Contribution(
                view: view,
                order: coordinator.contributions[nodeID]?.order ?? nextOrder
            )
        }
        coordinator.sync()
    }

    static func unregister(_ view: LUIAppKitToolbarAnchorView) {
        guard let nodeID = view.model?.id else { return }
        var emptyKeys: [ObjectIdentifier] = []
        for (key, coordinator) in coordinators {
            guard coordinator.contributions[nodeID]?.view === view else { continue }
            coordinator.contributions.removeValue(forKey: nodeID)
            if coordinator.contributions.isEmpty {
                coordinator.window?.toolbar = nil
                emptyKeys.append(key)
            } else {
                coordinator.sync()
            }
        }
        for key in emptyKeys {
            coordinators.removeValue(forKey: key)
        }
    }

    static func sync(_ view: LUIAppKitToolbarAnchorView) {
        guard let window = view.window else { return }
        coordinators[ObjectIdentifier(window)]?.sync()
    }

    private func sync() {
        contributions = contributions.filter { $0.value.view != nil }
        guard let window, !contributions.isEmpty else { return }
        let entries = toolbarEntries()
        let signature = entries.map { entry -> String in
            switch entry {
            case let .standard(identifier): return "standard:\(identifier.rawValue)"
            case .flexibleSpace: return "flexible"
            case let .child(id): return "child:\(id)"
            }
        }.joined(separator: "|")
        if signature != structuralSignature || window.toolbar == nil {
            structuralSignature = signature
            installToolbar(in: window)
        } else if let toolbar = window.toolbar {
            refreshItems(in: toolbar)
        }
    }

    private func placementRank(_ placement: String) -> Int {
        switch placement {
        case "navigation": return 0
        case "automatic": return 1
        case "principal": return 2
        case "secondary-action": return 3
        case "status": return 4
        case "primary-action": return 20
        case "confirmation-action": return 21
        case "cancellation-action": return 22
        case "destructive-action": return 23
        default: return 10
        }
    }

    private func toolbarEntries() -> [LUIAppKitToolbarEntry] {
        let ordered = contributions.values.compactMap { contribution -> LUIAppKitToolbarAnchorView? in
            contribution.view
        }.sorted { lhs, rhs in
            let lhsOrder = contributions[lhs.model?.id ?? -1]?.order ?? 0
            let rhsOrder = contributions[rhs.model?.id ?? -1]?.order ?? 0
            let lhsRank = placementRank(lhs.placement)
            let rhsRank = placementRank(rhs.placement)
            return lhsRank == rhsRank ? lhsOrder < rhsOrder : lhsRank < rhsRank
        }
        var leading: [LUIAppKitToolbarEntry] = []
        var middle: [LUIAppKitToolbarEntry] = []
        var trailing: [LUIAppKitToolbarEntry] = []
        var usesNavigation = false
        for anchor in ordered {
            guard let model = anchor.model else { continue }
            let childEntries: [LUIAppKitToolbarEntry] = model.children.map { childID in
                if anchor.backend?.model(id: childID)?.kind == .spacer {
                    return .flexibleSpace
                }
                return .child(childID)
            }
            switch anchor.placement {
            case "navigation":
                usesNavigation = true
                leading.append(contentsOf: childEntries)
            case "automatic", "principal", "secondary-action", "status":
                leading.append(contentsOf: childEntries)
            case "primary-action", "confirmation-action", "cancellation-action", "destructive-action":
                trailing.append(contentsOf: childEntries)
            default:
                middle.append(contentsOf: childEntries)
            }
        }
        var entries: [LUIAppKitToolbarEntry] = []
        if usesNavigation {
            entries.append(.standard(.sidebarTrackingSeparator))
        }
        entries.append(contentsOf: leading)
        entries.append(contentsOf: middle)
        if !trailing.isEmpty {
            entries.append(.flexibleSpace)
            entries.append(contentsOf: trailing)
        }
        return entries
    }

    private func installToolbar(in window: NSWindow) {
        let toolbar = NSToolbar(identifier: NSToolbar.Identifier("lui.window.toolbar"))
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarEntries().compactMap { entry in
            switch entry {
            case let .standard(identifier): return identifier
            case .flexibleSpace: return .flexibleSpace
            case let .child(id): return NSToolbarItem.Identifier("lui.toolbar.child.\(id)")
            }
        }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        if itemIdentifier == .flexibleSpace || itemIdentifier == .sidebarTrackingSeparator {
            return nil
        }
        guard let childID = Self.childID(from: itemIdentifier),
              let backend = backend(for: childID) else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        configure(item, childID: childID, backend: backend)
        return item
    }

    private func refreshItems(in toolbar: NSToolbar) {
        for item in toolbar.items {
            guard let childID = Self.childID(from: item.itemIdentifier),
                  let backend = backend(for: childID) else { continue }
            configure(item, childID: childID, backend: backend)
        }
    }

    private static func childID(from identifier: NSToolbarItem.Identifier) -> Int? {
        let prefix = "lui.toolbar.child."
        guard identifier.rawValue.hasPrefix(prefix) else { return nil }
        return Int(identifier.rawValue.dropFirst(prefix.count))
    }

    private func backend(for childID: Int) -> LUIAppleBackend? {
        for contribution in contributions.values {
            guard let view = contribution.view,
                  let backend = view.backend,
                  let model = view.model,
                  model.children.contains(childID) else { continue }
            return backend
        }
        return nil
    }

    private func configure(_ item: NSToolbarItem, childID: Int, backend: LUIAppleBackend) {
        guard let model = backend.model(id: childID) else { return }
        let label = model.accessibilityLabel(in: backend)
            ?? (!model.text.isEmpty ? model.text : model.buttonIconName)
        item.label = label
        item.paletteLabel = label
        item.toolTip = label
        item.isEnabled = model.isEnabled
        item.image = nil
        item.view = nil
        item.title = ""

        let target = targets[childID] ?? {
            let created = LUIAppKitToolbarButtonTarget(backend: backend, nodeID: childID)
            targets[childID] = created
            return created
        }()
        item.target = target
        item.action = #selector(LUIAppKitToolbarButtonTarget.performAction)

        if (model.kind == .button || model.kind == .toggleButton),
           case let .systemName(name) = backend.iconSource(for: model.buttonIconName),
           !model.buttonIconName.isEmpty,
           let symbol = NSImage(systemSymbolName: name, accessibilityDescription: label) {
            let button = LUIAppKitCircularToolbarButton()
            button.isBordered = false
            button.title = ""
            button.image = symbol.withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            )
            button.target = target
            button.action = #selector(LUIAppKitToolbarButtonTarget.performAction)
            button.isEnabled = model.isEnabled
            button.toolTip = label
            button.setAccessibilityLabel(label)
            if let hint = model.accessibilityHint(in: backend) {
                button.setAccessibilityHelp(hint)
            }
            if let identifier = model.accessibilityIdentifier(in: backend) {
                button.setAccessibilityIdentifier(identifier)
            }
            item.view = button
        } else {
            // Menus, text-only buttons, fields and binary controls keep their
            // native LUI representation. Substituting a toolbar title or a
            // press target here would discard the control's own behavior.
            let hosted = NSHostingView(
                rootView: LUIAnyNodeView(nodeID: childID, backend: backend)
                    .equatable()
                    .environment(\.luiInHoistedToolbar, true)
            )
            item.view = hosted
            if let width = model.surfaceWidth {
                hosted.widthAnchor.constraint(equalToConstant: CGFloat(width)).isActive = true
            }
            if let height = model.surfaceHeight {
                hosted.heightAnchor.constraint(equalToConstant: CGFloat(height)).isActive = true
            }
        }
    }
}

private struct LUIAppKitToolbarAnchor: NSViewRepresentable {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    let placement: String
    let stamp: Int

    func makeNSView(context: Context) -> LUIAppKitToolbarAnchorView {
        let view = LUIAppKitToolbarAnchorView()
        view.configure(model: model, backend: backend, placement: placement, stamp: stamp)
        return view
    }

    func updateNSView(_ view: LUIAppKitToolbarAnchorView, context: Context) {
        view.configure(model: model, backend: backend, placement: placement, stamp: stamp)
    }

    static func dismantleNSView(_ view: LUIAppKitToolbarAnchorView, coordinator: ()) {
        LUIAppKitToolbarCoordinator.unregister(view)
    }
}
#endif

private struct LUIToolbarView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    @ViewBuilder
    var body: some View {
        // The prop itself distinguishes inline from hoisted: absent means
        // inline content; any explicit value lifts the children into the
        // platform chrome at that placement.
        let placement = model.property(.placement)?.stringValue
        if placement == nil {
            inlineContent
        } else if placement == "bottom" {
            #if os(iOS)
            if #available(iOS 26.0, *) {
                LUIToolbarGroupAnchor(model: model, backend: backend, placement: .bottomBar)
            } else {
                inlineContent
            }
            #else
            // macOS has no bottom bar — fall back to the inline toolbar.
            inlineContent
            #endif
        } else if Self.toolbarPlacement(placement!) != nil {
            #if os(macOS)
            // NSHostingView-backed AppKit windows do not resolve SwiftUI
            // `.toolbar` modifiers into window chrome. Install the items in
            // the containing window's NSToolbar instead.
            LUIAppKitToolbarAnchor(
                model: model,
                backend: backend,
                placement: placement!,
                stamp: model.subtreeStamp
            )
            .frame(width: 0, height: 0)
            #else
            // Hoist children into the platform navigation chrome.
            if #available(iOS 26.0, *) {
                LUIToolbarGroupAnchor(
                    model: model, backend: backend, placement: Self.toolbarPlacement(placement!)!,
                    singleItem: placement == "navigation")
            } else {
                inlineContent
            }
            #endif
        } else {
            inlineContent
        }
    }

    private static func toolbarPlacement(_ value: String) -> ToolbarItemPlacement? {
        switch value {
        case "automatic": return .automatic
        case "navigation": return .navigation
        case "principal": return .principal
        case "primary-action": return .primaryAction
        case "secondary-action": return .secondaryAction
        case "status": return .status
        case "confirmation-action": return .confirmationAction
        case "cancellation-action": return .cancellationAction
        case "destructive-action": return .destructiveAction
        #if os(iOS)
        case "top-bar-leading": return .topBarLeading
        case "top-bar-trailing": return .topBarTrailing
        #endif
        default: return nil
        }
    }

    @ViewBuilder
    private var inlineContent: some View {
        let layout = LUIToolbarLayoutPolicy.layout(
            orientation: model.property(.orientation)?.stringValue,
            styleClass: model.derived.styleClass,
            childIDs: model.children
        )
        if layout.axis == .vertical {
            VStack(alignment: .leading, spacing: spacing) {
                children(model.children)
            }
        } else if !layout.scrollingChildIDs.isEmpty {
            HStack(spacing: CGFloat(LUIToolbarLayoutPolicy.outerSpacing(
                hasFixedChild: layout.fixedChildID != nil,
                requested: Double(spacing)
            ))) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: spacing) {
                        children(layout.scrollingChildIDs)
                    }
                    .padding(.leading, CGFloat(LUIToolbarLayoutPolicy.leadingInset(
                        model.derived.styleClass
                    )))
                }
                if let fixedChildID = layout.fixedChildID {
                    LUIAnyNodeView(nodeID: fixedChildID, backend: backend).equatable()
                }
            }
        } else {
            HStack(spacing: spacing) {
                children(model.children)
            }
        }
    }

    @ViewBuilder
    private func children(_ childIDs: [Int]) -> some View {
        ForEach(childIDs, id: \.self) { childID in
            LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
        }
    }

    private var spacing: CGFloat {
        CGFloat(model.property(.gap)?.intValue ?? 0)
    }

}

/// A hoisted (`placement` != nil) toolbar anchored by a single zero-size
/// carrier view whose `.toolbar` modifier emits one `ToolbarItem`/`ToolbarSpacer`
/// per segment — per-child `.toolbar` modifiers churned `ToolbarModel` into a
/// layout feedback loop, while a single `ToolbarItemGroup` loses the system's
/// per-item capsule fusion. `ToolbarContentBuilder` cannot emit a dynamic
/// list, so the builder enumerates a bounded arity; segments beyond the cap
/// are dropped rather than hoisted.
///
/// Applies `.help` from the node's accessibility label when the label is
/// non-empty — a modifier so the no-label case isn't a conditional view
/// type inside toolbar builders.
private struct LUIToolbarTooltip: ViewModifier {
    let childID: Int
    let backend: LUIAppleBackend

    @ViewBuilder
    func body(content: Content) -> some View {
        if let label = backend.model(id: childID)?
            .accessibilityLabel(in: backend),
            !label.isEmpty {
            content.help(label)
        } else {
            content
        }
    }
}

@available(iOS 26.0, macOS 26.0, *)
private struct LUIToolbarGroupAnchor: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    let placement: ToolbarItemPlacement
    /// `.navigation` accepts a single item — the whole group rides one
    /// `ToolbarItem` (ToolbarItemPlacement isn't Equatable, so callers pass
    /// this from the placement string).
    var singleItem = false

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .toolbar { content }
    }

    @ToolbarContentBuilder
    private var content: some ToolbarContent {
        if singleItem {
            // The leading navigation slot takes a single group — extra
            // .navigation items are demoted to the trailing cluster. A
            // ToolbarItemGroup keeps controls + breadcrumb at the leading
            // edge while giving each child its own bar item (Out-style
            // separate icons, not one shared capsule).
            ToolbarItemGroup(placement: placement) {
                ForEach(Array(navItems.indices), id: \.self) { index in
                    navItemView(at: index)
                }
            }
            .sharedBackgroundVisibility(navContainsMenu ? .hidden : .automatic)
        } else {
            if segments.count > 0 { segment(at: 0) }
            if segments.count > 1 { segment(at: 1) }
            if segments.count > 2 { segment(at: 2) }
            if segments.count > 3 { segment(at: 3) }
            if segments.count > 4 { segment(at: 4) }
            if segments.count > 5 { segment(at: 5) }
            if segments.count > 6 { segment(at: 6) }
            if segments.count > 7 { segment(at: 7) }
            if segments.count > 8 { segment(at: 8) }
            if segments.count > 9 { segment(at: 9) }
        }
    }

    @ToolbarContentBuilder
    private func segment(at index: Int) -> some ToolbarContent {
        switch segments[index] {
        case .spacer:
            ToolbarSpacer(.flexible, placement: placement)
        case .bare, .scrollCapsule, .capsule:
            ToolbarItem(placement: placement) {
                segmentView(at: index)
            }
            .sharedBackgroundVisibility(
                segmentOwnsCapsule(at: index) || segmentContainsMenu(at: index) ? .hidden : .automatic
            )
        }
    }

    /// The views a segment contributes inside its `ToolbarItem` — shared
    /// between the per-segment emission and the merged `.navigation` item.
    @ViewBuilder
    private func segmentView(at index: Int) -> some View {
        switch segments[index] {
        case .spacer:
            Spacer()
        case let .bare(childID):
            withTooltip(
                itemIdentity(LUIAnyNodeView(nodeID: childID, backend: backend).equatable(), at: index)
                    .environment(\.luiInHoistedToolbar, true),
                childID)
                .modifier(LUIToolbarMenuCapsule(
                    enabled: containsMenu(childID) && !ownsCapsule(childID)
                ))
        case let .scrollCapsule(childIDs):
            // scroll-leading: the leading controls live in a horizontally
            // scrolling fused capsule so a pinned trailing sibling stays
            // reachable when the content overflows the bar.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) { capsuleChildren(childIDs, at: index) }
                    .modifier(LUIToolbarMenuCapsule(enabled: childIDs.contains(where: containsMenu)))
            }
        case let .capsule(childIDs):
            // Consecutive interactive children fuse into one toolbar item so
            // the platform draws its shared capsule.
            capsuleView(childIDs, at: index)
        }
    }

    @ViewBuilder
    private func capsuleView(_ childIDs: [Int], at index: Int) -> some View {
        if childIDs.contains(where: containsMenu) {
            // The shared toolbar background clips a native Menu's hit cell.
            // Own one glass capsule without the compact ControlGroup host.
            HStack(spacing: 0) { capsuleChildren(childIDs, at: index) }
                .modifier(LUIToolbarMenuCapsule(enabled: true))
        } else {
            ControlGroup { capsuleChildren(childIDs, at: index) }
        }
    }

    private func capsuleChildren(_ childIDs: [Int], at index: Int) -> some View {
        ForEach(childIDs, id: \.self) { childID in
            itemIdentity(
                LUIAnyNodeView(nodeID: childID, backend: backend).equatable(),
                at: index,
                firstChild: childID == childIDs.first
            )
            .environment(\.luiInHoistedToolbar, true)
            .environment(\.luiInFusedCapsule, true)
            .modifier(LUIToolbarTooltip(childID: childID, backend: backend))
        }
    }

    private func segmentContainsMenu(at index: Int) -> Bool {
        switch segments[index] {
        case .spacer: false
        case let .bare(childID): containsMenu(childID)
        case let .capsule(childIDs), let .scrollCapsule(childIDs):
            childIDs.contains(where: containsMenu)
        }
    }

    private var navContainsMenu: Bool {
        navItems.contains { item in
            if case let .child(childID) = item { return containsMenu(childID) }
            return false
        }
    }

    private func isInteractiveNavigationCell(_ childID: Int) -> Bool {
        if containsMenu(childID) { return true }
        switch backend.model(id: childID)?.kind {
        case .button, .toggleButton, .toggleGroup, .checkbox, .switchControl,
             .toggle, .radioGroup, .select, .combobox, .menuItem,
             .menuTrigger, .textField, .secureField, .input, .searchField:
            return true
        default:
            return false
        }
    }

    // Recognize the public Menu cell and button-group composition only.
    // Menus nested in unrelated views do not change their toolbar owner.
    private func containsMenu(_ childID: Int) -> Bool {
        #if os(iOS)
        guard let child = backend.model(id: childID) else { return false }
        switch child.kind {
        case .menuTrigger: return true
        case .box where child.children.count == 1:
            return containsMenu(child.children[0])
        case .buttonGroup: return child.children.contains(where: containsMenu)
        default: return false
        }
        #else
        return false
        #endif
    }

    private func segmentOwnsCapsule(at index: Int) -> Bool {
        if case let .bare(childID) = segments[index] {
            return ownsCapsule(childID)
        }
        return false
    }

    /// Flat child/spacer list for the merged `.navigation` item — capsule
    /// segments expand so controls render as separate buttons, not one
    /// fused cluster.
    private enum NavItem {
        case spacer
        case child(Int)
    }

    private var navItems: [NavItem] {
        segments.flatMap { (segment) -> [NavItem] in
            switch segment {
            case .spacer: return [.spacer]
            case let .bare(childID): return [.child(childID)]
            case let .scrollCapsule(childIDs), let .capsule(childIDs):
                return childIDs.map(NavItem.child)
            }
        }
    }

    private var navIdentityIndex: Int? {
        navItems.firstIndex {
            if case .child = $0 { return true }
            return false
        }
    }

    @ViewBuilder
    private func navItemView(at index: Int) -> some View {
        switch navItems[index] {
        case .spacer:
            Spacer()
        case let .child(childID):
            let view = LUIAnyNodeView(nodeID: childID, backend: backend)
                .equatable()
                .environment(\.luiInHoistedToolbar, true)
                .modifier(LUIToolbarTooltip(childID: childID, backend: backend))
                .modifier(LUIToolbarMenuCapsule(
                    enabled: navContainsMenu && !ownsCapsule(childID)
                        && isInteractiveNavigationCell(childID)
                ))
            if index == navIdentityIndex,
               let identifier = model.accessibilityIdentifier(in: backend) {
                view
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(identifier)
            } else {
                view
            }
        }
    }

    /// Hoisted items surface the node's accessibility label as the macOS
    /// tooltip (`.help`), like Out's toolbar controls.
    private func withTooltip(_ content: some View, _ childID: Int) -> some View {
        content.modifier(LUIToolbarTooltip(childID: childID, backend: backend))
    }

    /// The zero-size anchor is invisible to accessibility, so a hoisted
    /// toolbar node's identifier would be dropped with it. Surface it on the
    /// first non-spacer item's content as a container element — children keep
    /// their own identifiers.
    @ViewBuilder
    private func itemIdentity(_ content: some View, at index: Int, firstChild: Bool = true) -> some View {
        if firstChild, index == identitySegmentIndex, let identifier = model.accessibilityIdentifier(in: backend) {
            content
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(identifier)
        } else {
            content
        }
    }

    /// Whether a bare item's node supplies its own glass capsule — in which
    /// case the bar's shared item background would only double the chrome.
    private func ownsCapsule(_ childID: Int) -> Bool {
        backend.model(id: childID)?.property(.background)?.stringValue == "glass"
    }

    private var identitySegmentIndex: Int? {
        segments.firstIndex { segment in
            if case .spacer = segment { return false }
            return true
        }
    }

    private enum Segment {
        case spacer
        case bare(Int)
        case capsule([Int])
        case scrollCapsule([Int])
    }

    /// Consecutive interactive children merge into one `ToolbarItem` carrying
    /// a `ControlGroup` (the fused toolbar capsule); spacers, text and
    /// non-interactive children stay bare so a principal title never gains
    /// chrome. A lone interactive child also takes the capsule path — with the
    /// `luiInHoistedToolbar` environment applied, icon-only controls floor at
    /// the 44pt bar-item hit target, so the whole cell hit-tests.
    private var segments: [Segment] {
        // scroll-leading keeps the last child pinned at the trailing edge;
        // the leading children scroll inside their own fused capsule so the
        // pinned item is never pushed off-screen by overflow.
        let pinnedID = LUIToolbarLayoutPolicy.pinsTrailing(
            model.derived.styleClass
        ) && model.children.count >= 2 ? model.children.last : nil
        if let pinnedID {
            return [
                .scrollCapsule(Array(model.children.dropLast())),
                .spacer,
                .capsule([pinnedID]),
            ]
        }
        var result: [Segment] = []
        var run: [Int] = []
        func appendInteractive(_ childIDs: [Int]) {
            guard !childIDs.isEmpty else { return }
            if childIDs.count == 1 {
                result.append(.bare(childIDs[0]))
            } else {
                result.append(.capsule(childIDs))
            }
        }
        func flush() {
            appendInteractive(run); run = []
        }
        for childID in model.children {
            switch backend.model(id: childID)?.kind {
            case .spacer:
                flush(); result.append(.spacer)
            case .buttonGroup:
                flush(); appendInteractive(backend.model(id: childID)?.children ?? [])
            case .button, .toggleButton, .toggleGroup, .checkbox, .switchControl,
                 .toggle, .radioGroup, .select, .combobox, .menuItem,
                 .menuTrigger, .textField,
                 .secureField, .input, .searchField:
                run.append(childID)
            default:
                flush(); result.append(.bare(childID))
            }
        }
        flush()
        return result
    }
}

@available(iOS 26.0, macOS 26.0, *)
struct LUIToolbarMenuCapsule: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
        }
    }
}

private struct LUIToastView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        HStack(spacing: 12) {
            ForEach(model.children, id: \.self) { childID in
                LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
            }
        }
        .padding()
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .shadow(radius: 8, y: 4)
        .offset(x: dragOffset)
        .gesture(dismissGesture)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            Text(verbatim: model.property(.accessibilityLabel)?.stringValue ?? "Notification")
        )
        .task(id: model.property(.duration)?.intValue) {
            let duration = model.property(.duration)?.intValue ?? 0
            guard duration > 0 else { return }
            try? await Task.sleep(for: .milliseconds(duration))
            guard !Task.isCancelled else { return }
            try? backend.performDismiss(node: model.id)
        }
    }

    private var dismissGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                dragOffset = value.translation.width
            }
            .onEnded { value in
                if abs(value.translation.width) >= 80 {
                    try? backend.performDismiss(node: model.id)
                    dragOffset = 0
                } else {
                    withAnimation(reduceMotion ? nil : .snappy) {
                        dragOffset = 0
                    }
                }
            }
    }
}

private struct LUIAvatarView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.luiSemanticColors) private var semanticColors

    var body: some View {
        let extent = CGFloat(model.surfaceWidth ?? model.surfaceHeight ?? 40)
        ZStack {
            avatarBackground
            if let image = model.avatarDisplayImage(in: backend) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else if model.text.isEmpty {
                Image(systemName: "person.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(avatarForeground)
            } else {
                Text(verbatim: model.text)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(avatarForeground)
            }
        }
        .frame(width: extent, height: extent)
        .compositingGroup()
        .clipShape(Circle())
    }

    private var avatarBackground: Color {
        LUIThemeColorResolver.color(
            model.property(.background)?.stringValue,
            semanticColors: semanticColors
        ) ?? Color.secondary.opacity(0.16)
    }

    private var avatarForeground: Color {
        LUIThemeColorResolver.color(
            model.property(.foreground)?.stringValue,
            semanticColors: semanticColors, foreground: true
        ) ?? .primary
    }
}

private struct LUIImageView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    @ViewBuilder
    var body: some View {
        if let image = model.imageDisplayImage(in: backend) {
            Image(decorative: image, scale: 1).resizable()
        } else if let source = model.property(.url)?.stringValue, !source.isEmpty,
           let url = URL(string: source) {
            LUILoadedImageView(model: model, backend: backend, url: url)
                .accessibilityLabel(model.property(.alt)?.stringValue ?? "")
        } else {
            Color.clear
        }
    }
}

private struct LUILinkView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.luiSemanticColors) private var semanticColors

    private var urlString: String {
        model.property(.url)?.stringValue ?? ""
    }

    private var tint: Color? {
        LUIThemeColorResolver.color(
            model.property(.foreground)?.stringValue,
            semanticColors: semanticColors, foreground: true
        )
    }

    var body: some View {
        if let url = URL(string: urlString) {
            Link(destination: url) { label }
                .tint(tint)
                .disabled(!model.isEnabled)
        } else {
            label
        }
    }

    @ViewBuilder
    private var label: some View {
        if model.visibleChildren.isEmpty {
            labelContent
        } else {
            ForEach(model.visibleChildren, id: \.self) { childID in
                LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
            }
        }
    }

    @ViewBuilder
    private var labelContent: some View {
        let iconName = model.buttonIconName
        let text = model.text.isEmpty ? urlString : model.text
        if iconName.isEmpty {
            Text(verbatim: text)
        } else if LUIButtonIconPlacementPolicy.usesVerticalLayout(
            model.buttonIconPlacement
        ) {
            VStack(spacing: 2) {
                linkIcon(iconName)
                Text(verbatim: text)
            }
        } else if model.buttonIconPlacement == "trailing" {
            HStack(spacing: 4) {
                Text(verbatim: text)
                linkIcon(iconName)
            }
        } else {
            HStack(spacing: 4) {
                linkIcon(iconName)
                Text(verbatim: text)
            }
        }
    }

    private func linkIcon(_ name: String) -> some View {
        LUIIconImage(source: backend.iconSource(for: name), bundle: backend.appIconBundle)
            .scaledToFit()
            .frame(width: 14, height: 14)
    }
}

private struct LUIFileImageView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @State private var image: CGImage?
    @State private var failed = false

    private var path: String {
        model.property(.path)?.stringValue ?? ""
    }

    private var maxPixelSize: Int {
        model.property(.maxPixelSize)?.intValue
            ?? LUIFileImageLoader.defaultMaxPixelSize
    }

    @ViewBuilder
    var body: some View {
        content
            .task(id: "\(maxPixelSize)|\(path)") {
                let source = "file:\(maxPixelSize)|\(path)"
                if let decoded = await LUIFileImageLoader.thumbnail(
                    path: path,
                    maxPixelSize: maxPixelSize
                ), !Task.isCancelled, backend.imageSourceKey(model) == source {
                    image = decoded
                    failed = false
                    if let size = await LUIFileImageLoader.naturalSize(path: path), !Task.isCancelled {
                        backend.reportLoadedImage(model: model, source: source, size: size)
                    }
                } else {
                    image = nil
                    failed = true
                }
            }
            .onDisappear {
                if backend.hostQueries.images[model.id]?.model === model {
                    backend.hostQueries.images[model.id] = nil
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if model.supportsPress {
            Button {
                try? backend.performPress(node: model.id)
            } label: {
                inner
            }
            .buttonStyle(.plain)
        } else {
            inner
        }
    }

    @ViewBuilder
    private var inner: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .aspectRatio(contentMode: model.property(.imageFit)?.stringValue == "fill" ? .fill : .fit)
                .frame(width: model.surfaceWidth.map(CGFloat.init),
                       height: model.surfaceHeight.map(CGFloat.init))
                .clipped()
        } else if failed {
            LUIIconImage(
                source: .systemName("photo"),
                bundle: backend.appIconBundle
            )
            .frame(width: 24, height: 24)
            .foregroundStyle(.secondary)
        } else {
            ProgressView()
                .controlSize(.small)
        }
    }
}

private struct LUIMediaSurfaceView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    @ViewBuilder
    var body: some View {
        if let frame = model.mediaSurfaceFrame(in: backend) {
            Image(decorative: frame, scale: 1)
                .resizable()
        } else if model.mediaSurfaceID == 0 {
            Color.clear
        } else {
            let components = model.mediaSurfacePlaceholderComponents
            Color(
                red: Double(components[0]) / 255,
                green: Double(components[1]) / 255,
                blue: Double(components[2]) / 255
            )
        }
    }
}

private struct LUINumberStepperView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        Stepper(
            model.text,
            value: Binding(
                get: {
                    min(
                        max(model.stepperValue, model.stepperRange.lowerBound),
                        model.stepperRange.upperBound
                    )
                },
                set: { try? backend.performValueChange(node: model.id, value: $0) }
            ),
            in: model.stepperRange,
            step: model.stepperStep
        )
        .disabled(!model.isEnabled)
    }
}

private struct LUIStepperView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(model.children.enumerated()), id: \.element) { index, childID in
                if let step = backend.model(id: childID) {
                    LUIStepView(
                        model: step,
                        index: index,
                        count: model.children.count,
                        active: model.activeStepIndex
                    )
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct LUIStepView: View {
    let model: LUINodeModel
    let index: Int
    let count: Int
    let active: Int

    private var state: String {
        if index < active { return "completed" }
        if index == active { return "active" }
        return "pending"
    }

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(state == "pending" ? Color.clear : Color.accentColor)
                    .stroke(state == "pending" ? Color.secondary : Color.accentColor)
                if state == "completed" {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                } else {
                    Text(verbatim: "\(index + 1)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(state == "active" ? .white : .secondary)
                }
            }
            .frame(width: 24, height: 24)
            Text(verbatim: model.text)
                .fontWeight(state == "active" ? .semibold : .regular)
                .foregroundStyle(state == "pending" ? .secondary : .primary)
            if index + 1 < count {
                Rectangle()
                    .fill(Color.secondary.opacity(0.35))
                    .frame(minWidth: 20, maxWidth: .infinity, maxHeight: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(model.text) (\(state))")
    }
}

private struct LUITimelineView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        VStack(alignment: .leading, spacing: CGFloat(model.property(.gap)?.intValue ?? 0)) {
            ForEach(model.children, id: \.self) { childID in
                if let child = backend.model(id: childID) {
                    LUINodeView(model: child, backend: backend)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct LUITimelineItemView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    @ViewBuilder
    var body: some View {
        if model.supportsPress {
            Button { try? backend.performPress(node: model.id) } label: { content }
                .buttonStyle(.plain)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 4) {
                indicator
                if model.timelineConnector {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.35))
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: model.timelineTitle).fontWeight(.semibold)
                if !model.timelineDescription.isEmpty {
                    Text(verbatim: model.timelineDescription)
                        .foregroundStyle(.secondary)
                }
                if !model.timelineMeta.isEmpty {
                    Text(verbatim: model.timelineMeta)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.supportsPress {
                LUIIconImage(
                    source: backend.iconSource(for: "chevron-right"),
                    bundle: backend.appIconBundle
                )
                    .frame(width: 14, height: 14)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(model.isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(model.timelineTitle)
    }

    @ViewBuilder
    private var indicator: some View {
        if !model.buttonIconName.isEmpty {
            LUIIconImage(
                source: backend.iconSource(for: model.buttonIconName),
                bundle: backend.appIconBundle
            )
                .frame(width: 16, height: 16)
                .padding(4)
                .background(indicatorColor.opacity(0.16), in: Circle())
                .foregroundStyle(indicatorColor)
        } else if !model.timelineIndicator.isEmpty {
            Text(verbatim: model.timelineIndicator)
                .font(.caption2.weight(.semibold))
                .frame(width: 24, height: 24)
                .background(indicatorColor.opacity(0.16), in: Circle())
                .foregroundStyle(indicatorColor)
        } else {
            Circle().fill(indicatorColor).frame(width: 10, height: 10).padding(7)
        }
    }

    private var indicatorColor: Color {
        switch model.buttonVariant {
        case "primary": .accentColor
        case "destructive": .red
        default: .secondary
        }
    }
}

private struct LUIInputGroupView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @FocusState private var focusedChild: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let entryID = model.children.first,
               let entry = backend.model(id: entryID) {
                LUITextControlView(model: entry, backend: backend, grouped: true)
                    .id(ObjectIdentifier(entry))
                    .focused($focusedChild, equals: entryID)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
            }
            if model.children.count == 2,
               let actions = backend.model(id: model.children[1]) {
                LUIInputGroupActionsView(
                    model: actions,
                    backend: backend,
                    focusedChild: $focusedChild
                )
            }
        }
        .background(systemBackground, in: shape)
        .overlay {
            shape.stroke(
                focusedChild == nil ? Color.secondary.opacity(0.35) : Color.accentColor,
                lineWidth: focusedChild == nil ? 1 : 2
            )
        }
        .clipShape(shape)
        .accessibilityElement(children: .contain)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 8)
    }

    private var systemBackground: Color {
        #if os(macOS)
        Color(nsColor: .textBackgroundColor)
        #else
        Color(uiColor: .secondarySystemBackground)
        #endif
    }
}

private struct LUIInputGroupActionsView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    var focusedChild: FocusState<Int?>.Binding?

    init(
        model: LUINodeModel,
        backend: LUIAppleBackend,
        focusedChild: FocusState<Int?>.Binding? = nil
    ) {
        self.model = model
        self.backend = backend
        self.focusedChild = focusedChild
    }

    var body: some View {
        let _ = model.revision
        HStack(spacing: CGFloat(model.property(.gap)?.intValue ?? 6)) {
            ForEach(model.children, id: \.self) { childID in
                if let child = backend.model(id: childID) {
                    if let focusedChild {
                        LUINodeView(model: child, backend: backend)
                            .focused(focusedChild, equals: childID)
                    } else {
                        LUINodeView(model: child, backend: backend)
                    }
                }
            }
        }
        .padding(.top, 4)
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }
}

enum LUISelectVisualPolicy {
    static let indicatorSystemName = "chevron.up.chevron.down"
    static let trailingInset: CGFloat = 12
    static let verticalInset: CGFloat = 8
}

enum LUIMenuPresentationPolicy {
    /// `.confirmationDialog` cannot represent disabled rows, nested submenu
    /// containers, or arbitrary non-item children — menus containing any of
    /// those keep the anchored popover so nothing is silently dropped.
    @MainActor
    static func usesAnchoredPopover(
        styleClass: String?,
        model: LUINodeModel?,
        backend: LUIAppleBackend
    ) -> Bool {
        if styleClass?.split(separator: " ").contains("anchored-popover") == true {
            return true
        }
        guard let model else { return false }
        var hasEnabledLeafItem = false
        for childID in model.children {
            guard let child = backend.model(id: childID) else { continue }
            switch child.kind {
            case .divider:
                continue
            case .menuItem:
                if !child.isEnabled {
                    return true
                }
                hasEnabledLeafItem = true
            default:
                return true
            }
        }
        // A confirmationDialog with zero actions renders an empty sheet.
        return !hasEnabledLeafItem
    }
}

private struct LUISelectView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        #if os(iOS)
        Button {
            try? backend.performPress(node: model.id)
        } label: {
            Label {
                Text(verbatim: displayText)
            } icon: {
                Image(systemName: "chevron.down")
            }
            .foregroundStyle(
                model.text.isEmpty ? Color.secondary : Color.accentColor
            )
        }
        .buttonStyle(.bordered)
        .disabled(!model.isEnabled)
        .accessibilityLabel(
            Text(verbatim: model.property(.accessibilityLabel)?.stringValue ?? displayText)
        )
        #else
        Button {
            try? backend.performPress(node: model.id)
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: displayText)
                Image(systemName: LUISelectVisualPolicy.indicatorSystemName)
            }
            .foregroundStyle(
                model.text.isEmpty ? Color.secondary : Color.accentColor
            )
            .padding(.trailing, LUISelectVisualPolicy.trailingInset)
            .padding(.vertical, LUISelectVisualPolicy.verticalInset)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.isEnabled)
        .accessibilityLabel(
            Text(verbatim: model.property(.accessibilityLabel)?.stringValue ?? displayText)
        )
        #endif
    }

    private var displayText: String {
        model.text.isEmpty
            ? (model.property(.placeholder)?.stringValue ?? "")
            : model.text
    }
}

private struct LUIComboboxView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @State private var draftState: LUITextDraftState
    @State private var focusMount = UUID()
    @FocusState private var focused: Bool

    init(model: LUINodeModel, backend: LUIAppleBackend) {
        self.model = model
        self.backend = backend
        _draftState = State(initialValue: LUITextDraftState(source: model.text))
    }

    var body: some View {
        #if os(iOS)
        HStack(spacing: 8) {
            textField
                .luiInputSurface(isFocused: focused)
            Button {
                try? backend.performPress(node: model.id)
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Show options")
        }
        .disabled(!model.isEnabled)
        #else
        HStack(spacing: 4) {
            textField
                .textFieldStyle(.plain)
            Button {
                try? backend.performPress(node: model.id)
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show options")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.background, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(.separator)
        }
        .disabled(!model.isEnabled)
        #endif
    }

    private var textField: some View {
        TextField(
            model.property(.placeholder)?.stringValue ?? "",
            text: Binding(
                get: { draftState.text },
                set: { next in
                    guard model.property(.readOnly)?.boolValue != true else { return }
                    draftState.edit(next)
                    try? backend.performTextChange(node: model.id, text: next)
                }
            )
        )
        .modifier(LUIReadOnlyTextControl(readOnly: model.property(.readOnly)?.boolValue == true))
        .autocorrectionDisabled()
        #if os(iOS)
        .textInputAutocapitalization(.never)
        #endif
        .focused($focused)
        .onSubmit {
            if model.supportsSubmit {
                try? backend.performSubmit(node: model.id)
            } else {
                try? backend.performPress(node: model.id)
            }
        }
        .onAppear {
            if model.requestsAutofocus { focused = true }
        }
        .task(id: backend.focusRequestToken(for: model) ?? focusMount) {
            await Task.yield()
            guard !Task.isCancelled, let token = backend.focusRequestToken(for: model),
                  backend.consumeFocusRequest(token, for: model) else { return }
            focused = true
        }
        .onDisappear {
            backend.controlFocusChanged(model: model, mount: focusMount, focused: false)
        }
        .onChange(of: model.text) { _, next in
            draftState.reconcile(source: next, focused: focused)
        }
        .onChange(of: model.requestsAutofocus) { _, _ in
            focused = true
        }
        .onChange(of: focused) { _, next in
            backend.controlFocusChanged(model: model, mount: focusMount, focused: next)
            // Only reconcile on blur when the app actually binds `text`:
            // an unbound field's wire value stays empty forever, so
            // resetting to it would erase the user's draft on every blur.
            if !next, model.property(.text) != nil {
                draftState.reconcile(source: model.text, focused: false)
            }
        }
    }
}

private struct LUIDropdownMenuView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    var isPresented = false
    var closeHostedMenu: (() -> Void)?

    @ViewBuilder
    var body: some View {
        if isPresented {
            ScrollView {
                menuItems
            }
            .frame(maxHeight: 420)
        } else {
            menuItems
                #if os(iOS)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 10)
                )
                #else
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .shadow(radius: 8, y: 4)
                #endif
        }
    }

    private var menuItems: some View {
        VStack(
            alignment: .leading,
            spacing: model.property(.gap)?.intValue.map(CGFloat.init) ??
                LUIDropdownMenuLayoutPolicy.contentSpacing
        ) {
            ForEach(model.children, id: \.self) { childID in
                LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
            }
        }
        .padding(LUIDropdownMenuLayoutPolicy.contentPadding)
        .frame(
            minWidth: model.surfaceMinWidth.map(CGFloat.init),
            maxWidth: model.surfaceMaxWidth.map(CGFloat.init) ?? (isStretch ? .infinity : nil),
            alignment: .leading
        )
#if os(macOS)
        .onExitCommand {
            if let closeHostedMenu {
                closeHostedMenu()
            } else {
                try? backend.performDismiss(node: model.id)
            }
        }
#endif
    }

    private var isStretch: Bool {
        model.property(.anchorAlignment)?.stringValue == "stretch"
    }
}

private struct LUIMenuItemView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    #if os(macOS)
    @Environment(\.isEnabled) private var isEnabled
    @State private var focusMount = UUID()
    @FocusState private var focused: Bool
    #endif

    var body: some View {
        let button = Button {
            try? backend.performPress(node: model.id)
        } label: {
            itemLabel(expands: true)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.isSelected ? .isSelected : [])
        .disabled(!model.isEnabled)
        #if os(macOS)
        button
            .focusable()
            .focused($focused)
            .onKeyPress(.return) {
                guard focused, isEnabled, model.isEnabled,
                      backend.model(id: model.id) === model else { return .ignored }
                try? backend.performPress(node: model.id)
                return .handled
            }
            .task(id: backend.focusRequestToken(for: model) ?? focusMount) {
                // Same pending-consume handshake as text controls: a
                // request issued before this view mounts is consumed here.
                await Task.yield()
                guard !Task.isCancelled, let token = backend.focusRequestToken(for: model),
                      backend.consumeFocusRequest(token, for: model) else { return }
                focused = true
            }
            .onDisappear {
                backend.controlFocusChanged(model: model, mount: focusMount, focused: false)
            }
            .onChange(of: focused) { _, next in
                backend.controlFocusChanged(model: model, mount: focusMount, focused: next)
            }
        #else
        button
        #endif
    }

    private var menuItemIconSize: CGFloat {
        switch model.property(.size)?.stringValue {
        case "sm": 16
        case "lg": 28
        default: LUIDropdownMenuLayoutPolicy.iconSize
        }
    }

    private var labelChildren: [Int] {
        model.flowChildren.filter { id in
            guard model.childData.layout[id]?.kind != .contextMenu else { return false }
            guard let child = backend.model(id: id) else { return true }
            return child.kind != .popover || !child.hasNativePopoverAnchor
        }
    }

    private func itemLabel(expands: Bool) -> some View {
        HStack(spacing: LUIDropdownMenuLayoutPolicy.itemSpacing) {
            if !model.buttonIconName.isEmpty {
                LUIIconImage(
                    source: backend.iconSource(for: model.buttonIconName),
                    bundle: backend.appIconBundle
                )
                    .frame(
                        width: menuItemIconSize,
                        height: menuItemIconSize
                    )
                    .modifier(LUIMenuItemForegroundModifier(model: model))
            }
            if !labelChildren.isEmpty {
                ForEach(labelChildren, id: \.self) { childID in
                    LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                        .allowsHitTesting(false)
                }
            } else {
                Text(verbatim: model.text.isEmpty
                    ? (model.accessibilityLabel(in: backend) ?? "") : model.text)
                    .modifier(LUIMenuItemForegroundModifier(
                        model: model,
                        usesExplicitForeground: false
                    ))
            }
            if expands {
                Spacer(minLength: LUIDropdownMenuLayoutPolicy.trailingSpacing)
            }
            if model.isSelected || model.isChecked {
                #if os(iOS)
                Image(systemName: "checkmark")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                #else
                Image(systemName: "checkmark")
                    .modifier(LUIMenuItemForegroundModifier(
                        model: model,
                        usesExplicitForeground: false
                    ))
                #endif
            }
        }
        .frame(
            maxWidth: expands ? .infinity : nil,
            minHeight: LUIDropdownMenuLayoutPolicy.itemMinimumHeight,
            alignment: .leading
        )
        .contentShape(Rectangle())
    }
}

private struct LUIMenuTriggerView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.luiInHoistedToolbar) private var inHoistedToolbar
    @Environment(\.luiSemanticColors) private var semanticColors

    private var menu: LUINodeModel? {
        model.children
            .first { model.childData.layout[$0]?.kind == .dropdownMenu }
            .flatMap { backend.model(id: $0) }
    }

    private var spokenLabel: String {
        let text = model.text
        if !text.isEmpty { return text }
        return model.property(.accessibilityLabel)?.stringValue ?? ""
    }

    /// The `capsule` style class marks the trigger as a cell inside a glass
    /// button capsule (`Lui_element_combine.buttons` menu actions): the label
    /// carries the cell's frame and hit shape so presses anywhere on the
    /// capsule open the menu, not just glyph presses. Icon-only cells fill
    /// their pinned wrapper; text cells stay hug-sized with the capsule's
    /// 12pt side padding inside the hit region.
    private var capsuleCell: Bool {
        model.derived.styleClassTokens.contains("capsule")
    }

    private var borderlessTrigger: Bool {
        model.derived.styleClassTokens.contains("borderless")
    }

    private var iconOnly: Bool {
        !model.buttonIconName.isEmpty && model.text.isEmpty
    }

    private var iconExtent: CGFloat {
        let size = capsuleCell && iconOnly ? "icon" : model.buttonSize
        return LUIButtonVisualPolicy.iconExtent(buttonSize: size)
    }

    // A single-child box is the public Menu sizing cell. Its constraints
    // must reach the native label; sizing only the wrapper leaves a smaller
    // toolbar button inside it. Do not inherit unrelated ancestor bounds.
    private var sizingCell: LUINodeModel? {
        guard let parentID = model.parent,
              let parent = backend.model(id: parentID),
              parent.kind == .box, parent.children == [model.id]
        else { return nil }
        return parent
    }

    private func minimumExtent(fixed: Int?, minimum: Int?, maximum: Int?) -> CGFloat? {
        if let minimum { return CGFloat(minimum) }
        return fixed == nil && maximum == nil ? 44 : nil
    }

    private var labelAlignment: Alignment {
        LUIButtonVisualPolicy.labelAlignment(
            textAlignment: model.property(.textAlignment)?.stringValue ?? "center"
        )
    }

    var body: some View {
        #if os(iOS)
        if inHoistedToolbar {
            // The toolbar owns the glass capsule; keep the native Menu's
            // button label at its declared size inside that capsule.
            menuControl.menuStyle(.button).buttonStyle(.plain)
        } else if borderlessTrigger {
            borderlessControl
        } else {
            menuControl
        }
        #else
        if borderlessTrigger {
            borderlessControl
        } else {
            menuControl
        }
        #endif
    }

    @ViewBuilder
    private var borderlessControl: some View {
        if let menu, let items = nativePickerItems(in: menu),
           items.contains(where: { $0.selected }) {
            #if os(macOS)
            LUIBorderlessPopupButton(
                items: items,
                enabled: model.isEnabled,
                foreground: borderlessForeground,
                accessibilityLabel: spokenLabel,
                accessibilityIdentifier: model.property(.accessibilityIdentifier)?.stringValue,
                onSelect: { try? backend.performPress(node: $0) }
            )
            .fixedSize()
            .offset(x: 3.5)
            #else
            menuControl.menuStyle(.borderlessButton)
            #endif
        } else {
            menuControl.menuStyle(.borderlessButton)
        }
    }

    private var borderlessForeground: Color {
        let name = LUIThemeColorPolicy.menuItemForegroundName(
            explicit: model.property(.foreground)?.stringValue,
            destructive: model.buttonVariant == "destructive"
        )
        return LUIThemeColorResolver.color(
            name,
            semanticColors: semanticColors,
            foreground: true
        ) ?? .primary
    }

    struct NativePickerItem: Identifiable {
        let id: Int
        let text: String
        let selected: Bool
        let checked: Bool
    }

    private func nativePickerItems(in menu: LUINodeModel) -> [NativePickerItem]? {
        var items: [NativePickerItem] = []
        for childID in menu.children {
            guard let item = backend.model(id: childID),
                  item.kind == .menuItem,
                  item.isEnabled,
                  !item.text.isEmpty
            else { return nil }
            items.append(NativePickerItem(
                id: childID,
                text: item.text,
                selected: item.isSelected,
                checked: item.isChecked
            ))
        }
        return items.isEmpty ? nil : items
    }

    private var menuControl: some View {
        Menu {
            if let menu {
                LUINativeMenuActions(model: menu, backend: backend)
            }
        } label: {
            HStack(spacing: 4) {
                if !model.buttonIconName.isEmpty {
                    LUIIconImage(
                        source: backend.iconSource(for: model.buttonIconName),
                        bundle: backend.appIconBundle
                    )
                    .scaledToFit()
                    .frame(width: iconExtent, height: iconExtent)
                    .modifier(LUIMenuItemForegroundModifier(model: model))
                }
                if !model.text.isEmpty {
                    Text(verbatim: model.text)
                        .font(
                            LUIButtonVisualPolicy.usesCaptionLabel(
                                styleClass: model.derived.styleClass
                            ) ? .caption : .body
                        )
                        .fontWeight(
                            LUIButtonVisualPolicy.usesSemiboldLabel(
                                styleClass: model.derived.styleClass
                            ) ? .semibold : nil
                        )
                        .modifier(LUIMenuItemForegroundModifier(model: model))
                }
            }
            .padding(.horizontal, capsuleCell && !iconOnly ? 12 : 0)
            .frame(
                maxWidth: capsuleCell && iconOnly ? .infinity : nil,
                maxHeight: capsuleCell ? .infinity : nil,
                alignment: labelAlignment
            )
            #if os(iOS)
            .frame(
                width: sizingCell?.surfaceWidth.map(CGFloat.init),
                height: sizingCell?.surfaceHeight.map(CGFloat.init),
                alignment: labelAlignment
            )
            .frame(
                minWidth: minimumExtent(
                    fixed: sizingCell?.surfaceWidth,
                    minimum: sizingCell?.surfaceMinWidth,
                    maximum: sizingCell?.surfaceMaxWidth
                ),
                maxWidth: sizingCell?.surfaceMaxWidth.map(CGFloat.init),
                minHeight: minimumExtent(
                    fixed: sizingCell?.surfaceHeight,
                    minimum: sizingCell?.surfaceMinHeight,
                    maximum: sizingCell?.surfaceMaxHeight
                ),
                maxHeight: sizingCell?.surfaceMaxHeight.map(CGFloat.init),
                alignment: labelAlignment
            )
            #endif
            .contentShape(Rectangle())
        }
        .disabled(!model.isEnabled)
        .accessibilityLabel(spokenLabel)
        .accessibilityIdentifier(
            model.property(.accessibilityIdentifier)?.stringValue ?? ""
        )
    }
}

#if os(macOS)
private struct LUIBorderlessPopupButton: NSViewRepresentable {
    let items: [LUIMenuTriggerView.NativePickerItem]
    let enabled: Bool
    let foreground: Color
    let accessibilityLabel: String
    let accessibilityIdentifier: String?
    let onSelect: (Int) -> Void

    func makeNSView(context: Context) -> LUIBorderlessPopupControl {
        let control = LUIBorderlessPopupControl(frame: .zero)
        control.onSelect = onSelect
        configure(control)
        return control
    }

    func updateNSView(_ control: LUIBorderlessPopupControl, context: Context) {
        control.onSelect = onSelect
        configure(control)
    }

    private func configure(_ control: LUIBorderlessPopupControl) {
        control.isBordered = false
        control.isEnabled = enabled
        control.font = .systemFont(ofSize: NSFont.systemFontSize)
        control.contentTintColor = NSColor(foreground)
        control.setAccessibilityLabel(accessibilityLabel)
        control.setAccessibilityIdentifier(accessibilityIdentifier)
        control.configure(items: items)
    }
}

private final class LUIBorderlessPopupControl: NSPopUpButton {
    var onSelect: ((Int) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect, pullsDown: false)
        target = self
        action = #selector(handleSelection(_:))
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        target = self
        action = #selector(handleSelection(_:))
    }

    func configure(items: [LUIMenuTriggerView.NativePickerItem]) {
        removeAllItems()
        for item in items {
            let menuItem = NSMenuItem(title: item.text, action: nil, keyEquivalent: "")
            menu?.addItem(menuItem)
            menuItem.representedObject = NSNumber(value: item.id)
            menuItem.state = item.selected || item.checked ? .on : .off
            if item.selected {
                select(menuItem)
            }
        }
    }

    @objc private func handleSelection(_ sender: NSPopUpButton) {
        guard let selected = sender.selectedItem,
              let id = (selected.representedObject as? NSNumber)?.intValue
        else { return }
        onSelect?(id)
    }
}
#endif

private struct LUIMenuItemForegroundModifier: ViewModifier {
    let model: LUINodeModel
    var usesExplicitForeground = true

    @Environment(\.luiSemanticColors) private var semanticColors

    func body(content: Content) -> some View {
        content
            .foregroundStyle(resolvedColor)
            .tint(resolvedColor)
    }

    private var resolvedColor: Color {
        let destructive = model.buttonVariant == "destructive"
        let name = usesExplicitForeground
            ? LUIThemeColorPolicy.menuItemForegroundName(
                explicit: model.property(.foreground)?.stringValue,
                destructive: destructive
            )
            : LUIThemeColorPolicy.menuItemTextForegroundName(
                destructive: destructive
            )
        return LUIThemeColorResolver.color(
            name,
            semanticColors: semanticColors,
            foreground: true
        ) ?? .primary
    }
}

private struct LUIListItemView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.luiSemanticColors) private var semanticColors
    let model: LUINodeModel
    let backend: LUIAppleBackend
    var isNativeListRow = false
    /// Whether this exact row was instantiated through the node view, which
    /// applies the shared surface modifier outside `LUIListItemView`.
    var hasNodeSurface = false
    /// Rows nested inside a parent toggle affordance (e.g. a DisclosureGroup
    /// label) leave taps to the parent so they don't fire twice.
    var suppressesPrimaryAction = false
    @State private var didLongPress = false

    var body: some View {
        Group {
            if !nestedRowIDs.isEmpty {
                // Disclosure rows: nested list-item children render as
                // collapsible rows under this row's label.
                DisclosureGroup(isExpanded: expansion) {
                    ForEach(nestedRowIDs, id: \.self) { rowID in
                        if let row = backend.model(id: rowID) {
                            LUIListItemView(
                                model: row,
                                backend: backend,
                                isNativeListRow: isNativeListRow
                            )
                            .id(rowID)
                        }
                    }
                } label: {
                    rowContent
                }
            } else if suppressesPrimaryAction || (!model.supportsPress && !model.isTreeItem) {
                // A content-only row must not install a tap recognizer above
                // native controls such as the graphical date/time picker.
                rowContent
            } else {
                switch LUIListItemInteractionPolicy.style(
                    hasInteractiveChildren: hasInteractiveChildren
                ) {
                case .button:
                    Button(action: performPrimaryAction) {
                        rowContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .accessibilityElement(children: .combine)
                            .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.isSelected ? .isSelected : [])
                    .modifier(LUIAccessibilityModifier(
                        model: model,
                        backend: backend,
                        preservesContainedChildren: false
                    ))
                case .composite:
                    rowContent
                        .contentShape(Rectangle())
                        .onTapGesture(perform: performPrimaryAction)
                        .accessibilityAction { performPrimaryAction() }
                }
            }
        }
        .modifier(LUIRowVisibilityModifier(rowID: model.id))
        .padding(.horizontal, usesSystemListInsets || hasExplicitPadding ? 0 : 12)
        .padding(.vertical, usesSystemListInsets || hasExplicitPadding ? 0 : verticalPadding)
        .frame(minHeight: LUIListItemLayoutPolicy.minimumHeight(
            isNativeListRow: isNativeListRow,
            isNavigationRow: isNavigationRow,
            isNavigationHeading: isNavigationHeading,
            explicitMinimumHeight: model.surfaceMinHeight
        ).map { CGFloat($0) })
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            model.isSelected ? selectionBackground : Color.clear,
            in: RoundedRectangle(cornerRadius: cornerRadius)
        )
        .modifier(LUIHoverEventsModifier(model: model, backend: backend, isActive: isNativeListRow))
        .modifier(
            LUIListItemSupplementaryGesturesModifier(
                model: model,
                backend: backend,
                didLongPress: $didLongPress
            )
        )
        .onKeyPress(.return) {
            guard model.supportsSubmit else { return .ignored }
            try? backend.performSubmit(node: model.id)
            return .handled
        }
        .modifier(LUIListRowSelectionTraitsModifier(
            isSelected: model.isSelected,
            usesPrimaryAction: usesPrimaryButton
        ))
        .disabled(!model.isEnabled)
        .modifier(LUIListItemSwipeActionsModifier(
            model: model,
            menu: swipeMenu,
            anchor: swipeActionsAnchor,
            backend: backend
        ))
        // Native-list rows are instantiated directly (not via LUIAnyNodeView),
        // so they never see LUIContextMenuModifier from the node path — attach
        // it here too so `context-menu` children work on every render path.
        .modifier(LUIContextMenuModifier(model: model, backend: backend))
        .modifier(LUIListRowAccessibilityModifier(
            model: model,
            backend: backend,
            usesPrimaryAction: usesPrimaryButton
        ))
    }

    private var usesPrimaryButton: Bool {
        nestedRowIDs.isEmpty
            && !suppressesPrimaryAction
            && (model.supportsPress || model.isTreeItem)
            && LUIListItemInteractionPolicy.style(
                hasInteractiveChildren: hasInteractiveChildren
            ) == .button
    }

    private var rowContent: some View {
        HStack(spacing: horizontalSpacing) {
            if model.isTreeItem {
                Spacer()
                    .frame(width: CGFloat(max((model.treeLevel ?? 1) - 1, 0)) * 14)
            }
            if showsTreeToggleChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(model.isExpanded == true ? 90 : 0))
                    .animation(.snappy, value: model.isExpanded)
                    .accessibilityHidden(true)
            }
            if !model.buttonIconName.isEmpty && model.buttonIconPlacement != "trailing" {
                LUIIconImage(
                    source: backend.iconSource(for: model.buttonIconName),
                    bundle: backend.appIconBundle
                )
                    .scaledToFit()
                    .frame(width: iconSize, height: iconSize)
                    .frame(width: isNativeListRow ? 24 : (isNavigationRow ? 22 : iconSize))
                    .foregroundStyle(
                        LUIThemeColorResolver.color(
                            model.property(.foreground)?.stringValue,
                            semanticColors: semanticColors, foreground: true
                        ) ?? (isNativeListRow ? Color.primary : Color.secondary)
                    )
            }
            if contentChildIDs.isEmpty || !model.text.isEmpty {
                Text(verbatim: model.text)
                    .font(isNavigationHeading ? .title3 : .body)
                    .fontWeight(
                        isNavigationHeading
                            ? .bold
                            : ((isNavigationRow && model.isSelected) ? .semibold : .regular)
                    )
                    .foregroundStyle(
                        LUIThemeColorResolver.color(
                            model.property(.foreground)?.stringValue,
                            semanticColors: semanticColors, foreground: true
                        ) ?? .primary
                    )
                    .lineLimit(1)
            }
            if !contentChildIDs.isEmpty {
                ForEach(contentChildIDs, id: \.self) { childID in
                    let child = model.childData.layout[childID]
                    LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                        .environment(\.luiIsNativeListRow, isNativeListRow)
                        .frame(
                            maxWidth: LUIListItemLayoutPolicy.stretchesChild(
                                kind: child?.kind,
                                grow: child?.grow
                            ) ? .infinity : nil,
                            alignment: .leading
                        )
                        .layoutPriority(child?.grow ?? 0)
                }
            }
            if usesInlineTrailingIcon {
                trailingIcon
            }
            if LUIListItemLayoutPolicy.showsTrailingSpacer(
                childGrows: hasGrowingVisibleChild
            ) {
                Spacer(minLength: 8)
            }
            if let contextMenu, !contextMenu.children.isEmpty, swipeMenu == nil,
               !model.derived.styleClassTokens.contains("context-menu-only") {
                Menu {
                    LUINativeMenuActions(model: contextMenu, backend: backend)
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("More actions")
                .accessibilityIdentifier(
                    contextMenu.property(.accessibilityIdentifier)?.stringValue ?? ""
                )
            }
            if !usesInlineTrailingIcon {
                trailingIcon
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var trailingIcon: some View {
        if !model.buttonIconName.isEmpty && model.buttonIconPlacement == "trailing" {
            LUIIconImage(
                source: backend.iconSource(for: model.buttonIconName),
                bundle: backend.appIconBundle
            )
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .foregroundStyle(.secondary)
        }
    }

    private var role: String { model.property(.role)?.stringValue ?? "" }
    private var hasExplicitPadding: Bool { model.property(.padding) != nil }
    private var usesSystemListInsets: Bool { isNativeListRow }
    private var isNavigationRow: Bool {
        role == "navigation" || role == "navigation-heading"
    }
    private var isNavigationHeading: Bool { role == "navigation-heading" }
    private var usesInlineTrailingIcon: Bool {
        LUIListItemLayoutPolicy.usesInlineTrailingIcon(
            isNavigationHeading: isNavigationHeading
        )
    }
    private var horizontalSpacing: CGFloat {
        if isNavigationHeading {
            return CGFloat(LUIListItemLayoutPolicy.navigationHeadingSpacing)
        }
        return isNativeListRow ? 12 : (isNavigationRow ? 10 : 8)
    }
    private var verticalPadding: CGFloat {
        isNavigationHeading ? 6 : (isNavigationRow ? 10 : 8)
    }
    private var cornerRadius: CGFloat {
        #if os(iOS)
        return 0
        #else
        return isNavigationRow ? 10 : 6
        #endif
    }
    private var explicitBackground: Color? {
        LUIThemeColorResolver.color(
            model.property(.background)?.stringValue,
            semanticColors: semanticColors
        )
    }

    private var selectionBackground: Color {
        if let explicitBackground {
            // Rows instantiated through the node view already paint the
            // explicit background in the shared surface modifier. Directly
            // instantiated rows (native list rows and disclosure children)
            // need the inner fill because they bypass that modifier.
            return hasNodeSurface ? .clear : explicitBackground
        }
        if isNavigationRow && colorScheme == .light {
            return Color.primary.opacity(0.06)
        }
        return Color.accentColor.opacity(isNavigationRow ? 0.12 : 0.16)
    }
    private var iconSize: CGFloat { isNativeListRow ? 18 : (isNavigationRow ? 18 : 16) }

    private func performPrimaryAction() {
        if didLongPress {
            didLongPress = false
        } else if model.isTreeItem {
            try? backend.performTreeTap(node: model.id)
        } else if model.supportsPress {
            try? backend.performPress(node: model.id)
        }
    }

    private var visibleChildren: [Int] {
        model.visibleChildren
    }

    /// Nested list-item children of a disclosure row.
    private var nestedRowIDs: [Int] {
        visibleChildren.filter { model.childData.layout[$0]?.kind == .listItem }
    }

    /// Content children rendered inside the row itself.
    private var contentChildIDs: [Int] {
        visibleChildren.filter { model.childData.layout[$0]?.kind != .listItem }
    }

    private var expansion: Binding<Bool> {
        Binding(
            get: { model.isExpanded ?? false },
            set: { newValue in
                guard model.supportsToggle else { return }
                try? backend.performToggle(node: model.id, checked: newValue)
            }
        )
    }

    private var hasInteractiveChildren: Bool {
        visibleChildren.contains(where: containsInteractiveControl)
    }

    private var hasGrowingVisibleChild: Bool {
        visibleChildren.contains { childID in
            let child = model.childData.layout[childID]
            return LUIListItemLayoutPolicy.stretchesChild(
                kind: child?.kind,
                grow: child?.grow
            )
        }
    }

    private func containsInteractiveControl(_ nodeID: Int) -> Bool {
        if let child = backend.model(id: nodeID) {
            switch child.kind {
            case .button, .toggleButton, .toggle, .radio, .slider, .textField,
                 .secureField, .input, .searchField, .textarea, .checkbox,
                 .switchControl, .select, .combobox, .menuItem, .listItem:
                return true
            default:
                return child.children.contains(where: containsInteractiveControl)
            }
        }
        if let extensionNode = backend.extensionModel(id: nodeID) {
            return backend.extensionIsInteractive(extensionNode)
                || extensionNode.children.contains(where: containsInteractiveControl)
        }
        return true
    }

    private var contextMenu: LUINodeModel? {
        model.childData.contextMenuID.flatMap { backend.model(id: $0) }
    }

    private var showsTreeToggleChevron: Bool {
        guard model.isTreeItem, model.supportsToggle else { return false }
        #if os(iOS)
        // iOS outline rows get their disclosure indicator from the system.
        return !isNativeListRow
        #else
        return true
        #endif
    }

    /// Swipe actions only fit enabled leaf items — menus containing dividers,
    /// submenus, disabled rows, or other children keep the ellipsis button.
    private var swipeMenu: LUINodeModel? {
        #if os(iOS)
        guard let menu = swipeActionsAnchor else { return nil }
        let items = menu.children.compactMap { backend.model(id: $0) }
        guard !items.isEmpty, items.allSatisfy({
            $0.kind == .menuItem && $0.isEnabled &&
                !$0.children.contains { backend.model(id: $0)?.kind == .dropdownMenu }
        }) else { return nil }
        return menu
        #else
        return nil
        #endif
    }

    /// Whether the row should keep a `.swipeActions` slot at all, decided only
    /// by the context-menu node's lifetime, so action membership and enabled
    /// changes never attach or detach the modifier. Toggling `.swipeActions` on a live
    /// collection cell makes SwiftUI re-create the cell; when that races a
    /// row-delete coalesced into the same batch update, the collection sees a
    /// stale item count and throws NSInternalInconsistencyException.
    private var swipeActionsAnchor: LUINodeModel? {
        #if os(iOS)
        guard isNativeListRow,
              !model.derived.styleClassTokens.contains("context-menu-only"),
              let contextMenu else { return nil }
        // An explicit swipe-actions child takes over the edges; the context
        // menu is not consumed and stays reachable via the ellipsis button.
        guard !model.children.contains(where: {
            backend.model(id: $0)?.kind == .swipeActions
        }) else { return nil }
        return contextMenu
        #else
        return nil
        #endif
    }
}

private struct LUIListRowSelectionTraitsModifier: ViewModifier {
    let isSelected: Bool
    let usesPrimaryAction: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if usesPrimaryAction {
            content
        } else {
            content.accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }
}

private struct LUIListRowAccessibilityModifier: ViewModifier {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    let usesPrimaryAction: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if usesPrimaryAction {
            content
        } else {
            content.modifier(LUIAccessibilityModifier(model: model, backend: backend))
        }
    }
}

private struct LUIListItemSupplementaryGesturesModifier: ViewModifier {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Binding var didLongPress: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if model.supportsDoublePress && model.supportsLongPress {
            content
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded {
                        guard model.supportsDoublePress, model.isEnabled else { return }
                        try? backend.performDoublePress(node: model.id)
                    }
                )
                .onLongPressGesture(
                    minimumDuration: LUIListItemInteractionPolicy.longPressMinimumDuration
                ) {
                    guard model.supportsLongPress, model.isEnabled else { return }
                    didLongPress = true
                    try? backend.performLongPress(node: model.id)
                }
        } else if model.supportsDoublePress {
            content.simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    guard model.isEnabled else { return }
                    try? backend.performDoublePress(node: model.id)
                }
            )
        } else if model.supportsLongPress {
            content.onLongPressGesture(
                minimumDuration: LUIListItemInteractionPolicy.longPressMinimumDuration
            ) {
                guard model.isEnabled else { return }
                didLongPress = true
                try? backend.performLongPress(node: model.id)
            }
        } else {
            content
        }
    }
}

private struct LUIListItemSwipeActionsModifier: ViewModifier {
    let model: LUINodeModel
    let menu: LUINodeModel?
    /// Presence of any menuItem in the row's context menu — the stable
    /// attachment decision for `.swipeActions` (see `swipeActionsAnchor`).
    let anchor: LUINodeModel?
    let backend: LUIAppleBackend

    @ViewBuilder
    func body(content: Content) -> some View {
        if swipeActions != nil {
            content
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    ForEach(actionIDs(on: .leading), id: \.self) { actionID in
                        if let action = backend.model(id: actionID) {
                            LUISwipeActionView(model: action, backend: backend)
                        }
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    ForEach(actionIDs(on: .trailing), id: \.self) { actionID in
                        if let action = backend.model(id: actionID) {
                            LUISwipeActionView(model: action, backend: backend)
                        }
                    }
                }
        } else if anchor != nil {
            // Keep the slot attached even while `menu` is nil (ineligible
            // items): detaching `.swipeActions` here would re-create the
            // collection cell and can crash coalesced batch updates.
            content.swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if let menu {
                    LUINativeMenuActions(model: menu, backend: backend)
                }
            }
        } else {
            content
        }
    }

    private var swipeActions: LUINodeModel? {
        model.children
            .first { model.childData.layout[$0]?.kind == .swipeActions }
            .flatMap { backend.model(id: $0) }
    }

    private enum SwipeEdge {
        case leading
        case trailing
    }

    private func actionIDs(on edge: SwipeEdge) -> [Int] {
        guard let swipeActions else { return [] }
        return swipeActions.children.filter { actionID in
            let action = backend.model(id: actionID)
            let isLeading = action?.property(.edge)?.stringValue == "leading"
            return edge == .leading ? isLeading : !isLeading
        }
    }
}

private struct LUISwipeActionLabel: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        if model.text.isEmpty {
            LUIIconImage(
                source: backend.iconSource(for: model.buttonIconName),
                bundle: backend.appIconBundle
            )
        } else if model.buttonIconName.isEmpty {
            Text(verbatim: model.text)
        } else {
            Label {
                Text(verbatim: model.text)
            } icon: {
                LUIIconImage(
                    source: backend.iconSource(for: model.buttonIconName),
                    bundle: backend.appIconBundle
                )
            }
        }
    }
}

private struct LUISwipeActionView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.luiSemanticColors) private var semanticColors

    var body: some View {
        Button(
            role: model.property(.variant)?.stringValue == "destructive"
                ? .destructive : nil
        ) {
            if model.supportsPress {
                try? backend.performPress(node: model.id)
            }
        } label: {
            LUISwipeActionLabel(model: model, backend: backend)
        }
        .disabled(!model.isEnabled)
        .tint(LUIThemeColorResolver.color(
            model.property(.background)?.stringValue,
            semanticColors: semanticColors
        ))
    }
}

private struct LUIRowVisibilityModifier: ViewModifier {
    let rowID: Int
    @Environment(\.luiListRowTracker) private var tracker

    @ViewBuilder
    func body(content: Content) -> some View {
        if let tracker {
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    tracker.updateRow(rowID, frame: frame)
                }
                .onDisappear { tracker.removeRow(rowID) }
        } else {
            content
        }
    }
}

enum LUIButtonIconPlacementPolicy {
    static func usesVerticalLayout(_ placement: String) -> Bool {
        placement == "top"
    }
}

enum LUIButtonSupplementaryGesturePolicy {
    static func installsLongPress(supportsLongPress: Bool) -> Bool {
        supportsLongPress
    }
}

enum LUIButtonVisualPolicy {
    static func usesBorderedStyle(variant: String) -> Bool {
        variant == "primary" || variant == "secondary" ||
            variant == "outline" || variant == "destructive"
    }

    static func iconExtent(buttonSize: String) -> CGFloat {
        switch buttonSize {
        case "sm": 16
        case "lg", "icon": 24
        default: 18
        }
    }

    static func usesIntrinsicHeight(
        variant: String,
        buttonSize: String,
        hasIcon: Bool
    ) -> Bool {
        variant == "ghost" && buttonSize != "icon" && !hasIcon
    }

    static func fillsAvailableWidth(grow: Double?) -> Bool {
        (grow ?? 0) > 0
    }

    static func contentHorizontalPadding(explicit: Int?) -> CGFloat {
        CGFloat(explicit ?? 0)
    }

    static func labelAlignment(textAlignment: String?) -> Alignment {
        switch textAlignment {
        case "center": .center
        case "end": .trailing
        default: .leading
        }
    }

    static func usesSemiboldLabel(styleClass: String?) -> Bool {
        styleClass?.split(separator: " ").contains("semibold") == true
    }

    static func usesCaptionLabel(styleClass: String?) -> Bool {
        styleClass?.split(separator: " ").contains("caption") == true
    }

    static func resolvedExtent(explicit: Int?, fallback: CGFloat?) -> CGFloat? {
        if let explicit {
            return CGFloat(explicit)
        }
        return fallback
    }

    static func defaultHeight(isNativeFormRow: Bool) -> CGFloat? {
        isNativeFormRow ? nil : 44
    }

    static func defaultWidth(
        buttonSize: String,
        usesMinimumTouchTarget: Bool
    ) -> CGFloat? {
        guard buttonSize == "icon" else { return nil }
        return usesMinimumTouchTarget ? 44 : 40
    }
}

private struct LUIButtonView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    let isToggle: Bool
    @FocusState private var focused: Bool
    #if os(macOS)
    @State private var focusMount = UUID()
    #endif
    @State private var held = false
    @State private var selected: Bool
    @Environment(\.luiIsNativeFormRow) private var isNativeFormRow
    @Environment(\.luiIsNativeListRow) private var isNativeListRow
    @Environment(\.luiInHoistedToolbar) private var inHoistedToolbar
    @Environment(\.luiInFusedCapsule) private var inFusedCapsule
    init(model: LUINodeModel, backend: LUIAppleBackend, isToggle: Bool = false) {
        self.model = model
        self.backend = backend
        self.isToggle = isToggle
        _selected = State(initialValue: model.isSelected)
    }

    var body: some View {
        sizedButton
            .accessibilityLabel(Text(verbatim: model.accessibilityLabel(in: backend)
                ?? (model.text.isEmpty ? model.buttonIconName : model.text)))
            .modifier(LUIOptionalAccessibilityHintModifier(hint: model.accessibilityHint(in: backend)))
            .modifier(LUIOptionalAccessibilityIdentifierModifier(
                identifier: model.accessibilityIdentifier(in: backend)
            ))
            .disabled(!model.isEnabled)
            #if os(macOS)
            .focusable()
            #endif
            .focused($focused)
            #if os(macOS)
            .task(id: backend.focusRequestToken(for: model) ?? focusMount) {
                // Same pending-consume handshake as text controls: a
                // request issued before this view mounts is consumed here.
                await Task.yield()
                guard !Task.isCancelled, let token = backend.focusRequestToken(for: model),
                      backend.consumeFocusRequest(token, for: model) else { return }
                focused = true
            }
            .onDisappear {
                backend.controlFocusChanged(model: model, mount: focusMount, focused: false)
            }
            .onChange(of: focused) { _, next in
                backend.controlFocusChanged(model: model, mount: focusMount, focused: next)
            }
            #endif
            .onAppear { requestFocusIfNeeded() }
            // autofocus is an edge-triggered focus request: any transition
            // counts, so repeated requests refocus even when the flag was
            // already true while the control was unfocused.
            .onChange(of: model.requestsAutofocus) { _, _ in
                focused = true
            }
            .onChange(of: model.isSelected) { _, modelSelected in
                if isToggle {
                    selected = modelSelected
                }
            }
            // Do not create a dormant GestureViewChild for ordinary buttons.
            // On iOS 18, replacing a retained button during an action can leave
            // that unused graph child reading an invalid input on the next touch.
            .modifier(
                LUIButtonLongPressModifier(
                    installed: LUIButtonSupplementaryGesturePolicy.installsLongPress(
                        supportsLongPress: model.supportsLongPress
                    ),
                    action: {
                        guard model.isEnabled else { return }
                        held = true
                        try? backend.performLongPress(node: model.id)
                        // A long-press released outside the button never runs the
                        // Button action that would reset `held` — clear it shortly
                        // after so it can't swallow the next tap.
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 300_000_000)
                            held = false
                        }
                    }
                )
            )
            .modifier(
                LUISecondaryLongPressModifier(
                    enabled: model.supportsLongPress && model.isEnabled,
                    action: { try? backend.performLongPress(node: model.id) }
                )
            )
            .modifier(
                LUISelectedButtonModifier(
                    selected: isToggle ? selected : model.isSelected,
                    showsSelectionTint: isToggle && !isTabTrigger
                )
            )
    }

    @ViewBuilder
    private var sizedButton: some View {
        let control = styledButton
            .controlSize(controlSize)
            .frame(
                maxWidth: LUIButtonVisualPolicy.fillsAvailableWidth(
                    grow: model.derived.grow
                ) ? .infinity : nil,
                alignment: LUIButtonVisualPolicy.labelAlignment(
                    textAlignment: model.property(.textAlignment)?.stringValue
                )
            )
            .frame(
                width: buttonWidth,
                height: buttonHeight
            )
        if usesDefaultTouchCell {
            control
                // Reserve space after native styling so its padding does not enlarge chrome.
                // A minimum keeps Dynamic Type intrinsic height unconstrained.
                .frame(
                    minWidth: minimumControlExtent(
                        fixed: model.surfaceWidth,
                        minimum: model.surfaceMinWidth,
                        maximum: model.surfaceMaxWidth
                    ),
                    maxWidth: model.surfaceMaxWidth.map(CGFloat.init),
                    minHeight: minimumControlExtent(
                        fixed: model.surfaceHeight,
                        minimum: model.surfaceMinHeight,
                        maximum: model.surfaceMaxHeight
                    ),
                    maxHeight: model.surfaceMaxHeight.map(CGFloat.init)
                )
                .contentShape(Rectangle())
                .modifier(LUIOptionalClipModifier(
                    cornerRadius: 0,
                    clipsContent: model.surfaceMaxWidth != nil || model.surfaceMaxHeight != nil
                ))
        } else {
            control
        }
    }

    @ViewBuilder
    private var styledButton: some View {
        if isTabTrigger {
            button
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    model.isSelected ? tabBackground : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .shadow(
                    color: model.isSelected ? .black.opacity(0.08) : .clear,
                    radius: model.isSelected ? 1 : 0,
                    y: model.isSelected ? 1 : 0
                )
        } else if #available(iOS 26.0, macOS 26.0, *) {
            glassButton
        } else {
            legacyButton
        }
    }

    @available(iOS 26.0, macOS 26.0, *)
    @ViewBuilder
    private var glassButton: some View {
        if inFusedCapsule {
            button.buttonStyle(.borderless)
        } else if inHoistedToolbar {
            button.buttonStyle(.automatic)
        } else if LUINavigationFormRowPolicy.usesAutomaticButtonStyle(
            isNativeFormRow: usesNativeWholeFormRow,
            variant: model.buttonVariant
        ) {
            button.foregroundStyle(.tint)
        } else if isNativeListRow && isIconOnly
            && (model.buttonVariant.isEmpty || model.buttonVariant == "default")
        {
            button.buttonStyle(.borderless)
        } else {
            switch model.buttonVariant {
            case "primary":
                button.buttonStyle(.glassProminent).foregroundStyle(.white)
            case "secondary":
                button.buttonStyle(.glass).tint(.secondary)
            case "outline":
                button.buttonStyle(.glass)
            case "destructive":
                button.buttonStyle(.glassProminent).tint(.red).foregroundStyle(.white)
            case "ghost":
                button.buttonStyle(.borderless)
            default:
                button.buttonStyle(.glass)
            }
        }
    }

    @ViewBuilder
    private var legacyButton: some View {
        switch model.buttonVariant {
        case "primary":
            // Prominent buttons pin the label to white: an ambient
            // `foregroundStyle` from the host app would otherwise bleed
            // through `.borderedProminent` and render dark text on the
            // accent fill. Matches Android's onPrimary/onError label color.
            button.buttonStyle(.borderedProminent).foregroundStyle(.white)
        case "secondary":
            button.buttonStyle(.bordered).tint(.secondary)
        case "outline":
            button.buttonStyle(.bordered)
        case "destructive":
            button.buttonStyle(.borderedProminent).tint(.red).foregroundStyle(.white)
        case "ghost":
            button.buttonStyle(.borderless)
        default:
            if LUINavigationFormRowPolicy.usesBorderlessButtonStyle(
                isNativeListRow: isNativeListRow,
                variant: model.buttonVariant
            ) {
                button.buttonStyle(.borderless)
            } else if LUINavigationFormRowPolicy.usesAutomaticButtonStyle(
                isNativeFormRow: usesNativeWholeFormRow,
                variant: model.buttonVariant
            ) {
                button.foregroundStyle(.tint)
            } else if !model.buttonIconName.isEmpty && model.text.isEmpty {
                button.buttonStyle(.borderless)
            } else {
                button.buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private var button: some View {
        if let contextMenu, !model.derived.styleClassTokens.contains("context-menu-only") {
            Menu {
                LUINativeMenuActions(model: contextMenu, backend: backend)
            } label: {
                buttonLabel
            }
        } else {
            Button {
                if held {
                    held = false
                } else if isToggle {
                    selected.toggle()
                    try? backend.performToggle(node: model.id, checked: selected)
                } else {
                    try? backend.performPress(node: model.id)
                }
            } label: {
                buttonLabel
            }
        }
    }

    private var buttonLabel: some View {
        label
            .accessibilityHidden(true)
            .font(
                LUIButtonVisualPolicy.usesCaptionLabel(
                    styleClass: model.derived.styleClass
                ) ? .caption : .body
            )
            .padding(
                .horizontal,
                LUIButtonVisualPolicy.contentHorizontalPadding(
                    explicit: model.property(.paddingHorizontal)?.intValue
                )
            )
            .fontWeight(
                LUIButtonVisualPolicy.usesSemiboldLabel(
                    styleClass: model.derived.styleClass
                ) ? .semibold : nil
            )
            .lineLimit(1)
            .frame(
                maxWidth: LUIButtonVisualPolicy.fillsAvailableWidth(
                    grow: model.derived.grow
                ) ? .infinity : nil,
                alignment: LUIButtonVisualPolicy.labelAlignment(
                    textAlignment: model.property(.textAlignment)?.stringValue
                )
            )
            .frame(
                width: buttonWidth,
                height: buttonHeight
            )
            .contentShape(Rectangle())
    }

    private var contextMenu: LUINodeModel? {
        model.children
            .first { model.childData.layout[$0]?.kind == .contextMenu }
            .flatMap { backend.model(id: $0) }
    }

    private var labelChildren: [Int] {
        model.children.filter { model.childData.layout[$0]?.kind != .contextMenu }
    }

    @ViewBuilder
    private var label: some View {
        if !labelChildren.isEmpty {
            HStack(spacing: 0) {
                ForEach(labelChildren, id: \.self) { childID in
                    LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                }
            }
            .allowsHitTesting(false)
        } else if model.buttonIconName.isEmpty {
            Text(verbatim: model.text)
        } else if model.text.isEmpty {
            icon
        } else if LUIButtonIconPlacementPolicy.usesVerticalLayout(
            model.buttonIconPlacement
        ) {
            VStack(spacing: 2) {
                icon
                Text(verbatim: model.text)
                    .font(.caption2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(height: 14)
            }
        } else if model.buttonIconPlacement == "trailing" {
            HStack(spacing: 8) {
                Text(verbatim: model.text)
                icon
            }
        } else {
            HStack(spacing: 8) {
                icon
                Text(verbatim: model.text)
            }
        }
    }

    @ViewBuilder private var icon: some View {
        if (model.property(.styleClass)?.stringValue ?? "").split(separator: " ").contains("system-toolbar-icon"),
           case let .systemName(name) = backend.iconSource(for: model.buttonIconName) {
            // Preserve SF Symbols' optical sizing rather than stretching every
            // glyph to fill a square (which makes plus/search look oversized).
            Image(systemName: name)
                .font(.system(size: 20, weight: .regular))
                .imageScale(.medium)
                .symbolRenderingMode(.monochrome)
                .frame(width: 24, height: 24)
        } else {
            LUIIconImage(
                source: backend.iconSource(for: model.buttonIconName),
                bundle: backend.appIconBundle
            )
                .scaledToFit()
                .frame(
                    width: iconExtent,
                    height: iconExtent
                )
        }
    }

    private var iconExtent: CGFloat {
        let visualExtent: CGFloat = usesDefaultTouchCell && isIconOnly && model.buttonSize == "default"
            ? 20 : LUIButtonVisualPolicy.iconExtent(buttonSize: model.buttonSize)
        let maximumWidth = usesDefaultTouchCell ? model.surfaceMaxWidth.map(CGFloat.init) : nil
        let maximumHeight = usesDefaultTouchCell ? model.surfaceMaxHeight.map(CGFloat.init) : nil
        return min(
            visualExtent,
            buttonWidth ?? .greatestFiniteMagnitude,
            buttonHeight ?? .greatestFiniteMagnitude,
            maximumWidth ?? .greatestFiniteMagnitude,
            maximumHeight ?? .greatestFiniteMagnitude
        )
    }

    private var controlSize: ControlSize {
        switch model.buttonSize {
        case "sm": .small
        case "lg": .large
        default: .regular
        }
    }

    private var buttonHeight: CGFloat? {
        let height = LUIButtonVisualPolicy.resolvedExtent(
            explicit: model.surfaceHeight,
            fallback: nil
        )
        return hitTargetFloor(height)
    }

    private var buttonWidth: CGFloat? {
        // Explicit bounds own this axis, including size=icon. Do not retain
        // its fixed fallback width underneath a caller's smaller hit cell.
        let hasWidthBounds = model.surfaceMinWidth != nil || model.surfaceMaxWidth != nil
        let width = LUIButtonVisualPolicy.resolvedExtent(
            explicit: model.surfaceWidth,
            fallback: usesDefaultTouchCell && hasWidthBounds ? nil : LUIButtonVisualPolicy.defaultWidth(
                buttonSize: model.buttonSize,
                usesMinimumTouchTarget: usesMinimumTouchTarget
            )
        )
        return hitTargetFloor(width)
    }

    private var isIconOnly: Bool {
        labelChildren.isEmpty && !model.buttonIconName.isEmpty && model.text.isEmpty
    }

    private var usesDefaultTouchCell: Bool {
        usesMinimumTouchTarget && !inHoistedToolbar && !usesNativeWholeFormRow
    }

    // Only a direct default Form button uses the native automatic whole-row action.
    // Explicit variants and nested controls need independent touch cells.
    private var usesNativeWholeFormRow: Bool {
        guard usesMinimumTouchTarget else { return isNativeFormRow }
        guard LUINavigationFormRowPolicy.usesAutomaticButtonStyle(
            isNativeFormRow: isNativeFormRow,
            variant: model.buttonVariant
        ), let parentID = model.parent,
              let parent = backend.model(id: parentID) else { return false }
        return LUINavigationFormSheetPolicy.isForm(
            parent.derived.styleClass
        )
    }

    /// Explicit per-axis constraints opt out of the default 44pt minimum.
    /// Small control size changes visual chrome, not the reserved hit cell.
    private func minimumControlExtent(fixed: Int?, minimum: Int?, maximum: Int?) -> CGFloat? {
        guard usesDefaultTouchCell else { return nil }
        if let minimum { return CGFloat(minimum) }
        return fixed == nil && maximum == nil ? 44 : nil
    }

    /// Hoisted icon-only controls keep the platform's 44pt bar-item hit target:
    /// the floor rides on the label frame (inside the `Button`) so the
    /// `contentShape` covers the whole cell rather than just the glyph.
    private func hitTargetFloor(_ extent: CGFloat?) -> CGFloat? {
        guard isIconOnly, inHoistedToolbar, usesMinimumTouchTarget else { return extent }
        return max(extent ?? 0, 44)
    }

    private var usesMinimumTouchTarget: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    private func requestFocusIfNeeded() {
        if model.requestsAutofocus { focused = true }
    }

    private var isTabTrigger: Bool {
        guard let parent = model.parent else { return false }
        return backend.model(id: parent)?.kind == .tabs
    }

    private var tabBackground: Color {
#if os(macOS)
        Color(nsColor: .controlBackgroundColor)
#else
        Color(uiColor: .secondarySystemBackground)
#endif
    }
}

enum LUIHorizontalFocusKey {
    case left
    case right
    case home
    case end
}

enum LUIHorizontalFocus {
    static func isEligible(parent: LUINodeKind, child: LUINodeKind) -> Bool {
        switch parent {
        case .tabs: child == .button
        case .buttonGroup: child == .button || child == .toggleButton
        case .toggleGroup: child == .toggleButton
        case .breadcrumb, .pagination: child == .button
        default: false
        }
    }

    static func nextIndex(
        current: Int?,
        key: LUIHorizontalFocusKey,
        enabled: [Bool]
    ) -> Int? {
        let candidates = enabled.indices.filter { enabled[$0] }
        guard let first = candidates.first, let last = candidates.last else { return nil }
        switch key {
        case .home: return first
        case .end: return last
        case .left, .right:
            guard let current, let position = candidates.firstIndex(of: current) else {
                return first
            }
            let offset = key == .right ? 1 : candidates.count - 1
            return candidates[(position + offset) % candidates.count]
        }
    }
}

enum LUIHorizontalGroupDefaults {
    static func gap(for kind: LUINodeKind) -> Int {
        kind == .pagination ? 2 : 4
    }
}

private struct LUISegmentedTabsView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    static func supports(model: LUINodeModel) -> Bool {
        // A segmented Picker models a single selection and has no per-segment
        // disabled state — groups that need either keep the button-row path.
        // The scan runs once per commit into `childData`.
        model.childData.segmentedTabsSupported
    }

    private var segments: [LUINodeModel] {
        model.children.compactMap { backend.model(id: $0) }
    }

    private var selection: Binding<Int?> {
        Binding(
            get: { segments.first(where: \.isSelected)?.id },
            set: { nodeID in
                guard let nodeID,
                      let segment = backend.model(id: nodeID),
                      segment.supportsPress else { return }
                try? backend.performPress(node: nodeID)
            }
        )
    }

    var body: some View {
        Picker(selection: selection) {
            ForEach(segments, id: \.id) { segment in
                segmentLabel(segment).tag(segment.id as Int?)
            }
        } label: {
            Text(verbatim: model.accessibilityLabel(in: backend) ?? "")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    @ViewBuilder
    private func segmentLabel(_ segment: LUINodeModel) -> some View {
        if segment.buttonIconName.isEmpty {
            Text(verbatim: segment.text)
                .modifier(LUIOptionalAccessibilityHintModifier(hint: segment.accessibilityHint(in: backend)))
        } else {
            Label {
                Text(verbatim: segment.text)
            } icon: {
                LUIIconImage(
                    source: backend.iconSource(for: segment.buttonIconName),
                    bundle: backend.appIconBundle
                )
            }
            .modifier(LUIOptionalAccessibilityHintModifier(hint: segment.accessibilityHint(in: backend)))
        }
    }
}

private struct LUIHorizontalGroupView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @FocusState private var focusedChild: Int?

    var body: some View {
        let childIDs = model.flowChildren
        HStack(
            alignment: verticalAlignment,
            spacing: spacing
        ) {
            if main == "center" || main == "end" {
                Spacer(minLength: 0)
            }
            ForEach(Array(childIDs.enumerated()), id: \.element) { index, childID in
                if let child = backend.model(id: childID) {
                    if model.kind == .breadcrumb && index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    groupChild(child)
                        .environment(\.luiInFusedCapsule, groupCarriesGlass)
                        .frame(
                            maxWidth: child.derived.grow > 0
                                ? .infinity : nil
                        )
                        .layoutPriority(child.derived.grow)
                }
                if main == "space_between" && index < childIDs.count - 1 {
                    Spacer(minLength: gap)
                }
            }
            if main == "start" || main == "center" {
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .contain)
        .onAppear {
            if focusedChild == nil,
               let requested = eligibleChildren.first(where: { $0.requestsAutofocus }) {
                focusedChild = requested.id
            }
        }
        .onKeyPress { press in
            guard let key = focusKey(press.key) else { return .ignored }
            let children = eligibleChildren
            let current = focusedChild.flatMap { focused in
                children.firstIndex(where: { $0.id == focused })
            }
            let target = LUIHorizontalFocus.nextIndex(
                current: current,
                key: key,
                enabled: children.map(\.isEnabled)
            )
            guard let target else { return .ignored }
            focusedChild = children[target].id
            return .handled
        }
    }

    /// A `button_group` that draws its own glass capsule — children must not
    /// draw their own glass on top or each cell gets an inner circle.
    private var groupCarriesGlass: Bool {
        model.kind == .buttonGroup
            && model.property(.background)?.stringValue == "glass"
    }

    @ViewBuilder
    private func groupChild(_ child: LUINodeModel) -> some View {
        if isEligible(child) {
            LUIAnyNodeView(nodeID: child.id, backend: backend)
                .focused($focusedChild, equals: child.id)
        } else {
            LUIAnyNodeView(nodeID: child.id, backend: backend)
        }
    }

    private var eligibleChildren: [LUINodeModel] {
        model.flowChildren.compactMap(backend.model).filter(isEligible)
    }

    private func isEligible(_ child: LUINodeModel) -> Bool {
        LUIHorizontalFocus.isEligible(parent: model.kind, child: child.kind)
    }

    private func focusKey(_ key: KeyEquivalent) -> LUIHorizontalFocusKey? {
        switch key {
        case .leftArrow: .left
        case .rightArrow: .right
        case KeyEquivalent(Character("\u{F729}")): .home
        case KeyEquivalent(Character("\u{F72B}")): .end
        default: nil
        }
    }

    private var gap: CGFloat {
        CGFloat(
            model.property(.gap)?.intValue ??
                LUIHorizontalGroupDefaults.gap(for: model.kind)
        )
    }

    private var main: String? {
        model.property(.main)?.stringValue
    }

    private var spacing: CGFloat {
        main == "space_between" ? 0 : gap
    }

    private var verticalAlignment: VerticalAlignment {
        switch model.property(.cross)?.stringValue ?? "center" {
        case "start": .top
        case "end": .bottom
        default: .center
        }
    }
}

private struct LUISecondaryLongPressModifier: ViewModifier {
    let enabled: Bool
    let action: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
#if os(macOS)
        content.overlay {
            LUISecondaryLongPressCapture(enabled: enabled, action: action)
        }
#else
        content
#endif
    }
}

private struct LUIButtonLongPressModifier: ViewModifier {
    let installed: Bool
    let action: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if installed {
            content.simultaneousGesture(
                LongPressGesture(minimumDuration: 0.35)
                    .onEnded { _ in action() }
            )
        } else {
            content
        }
    }
}

#if os(macOS)
private struct LUISecondaryLongPressCapture: NSViewRepresentable {
    let enabled: Bool
    let action: () -> Void

    func makeNSView(context: Context) -> LUISecondaryLongPressView {
        let view = LUISecondaryLongPressView()
        view.isLongPressEnabled = enabled
        view.onLongPress = action
        return view
    }

    func updateNSView(_ view: LUISecondaryLongPressView, context: Context) {
        view.isLongPressEnabled = enabled
        view.onLongPress = action
    }
}

final class LUISecondaryLongPressView: NSView {
    var isLongPressEnabled = false
    var onLongPress: () -> Void = {}

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isLongPressEnabled, bounds.contains(point), let event = window?.currentEvent else {
            return nil
        }
        if event.type == .rightMouseDown ||
            (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
            return self
        }
        return nil
    }

    override func rightMouseDown(with event: NSEvent) {
        handleSecondaryActivation()
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            handleSecondaryActivation()
        } else {
            super.mouseDown(with: event)
        }
    }

    func handleSecondaryActivation() {
        if isLongPressEnabled { onLongPress() }
    }
}
#endif

private struct LUISelectedButtonModifier: ViewModifier {
    let selected: Bool
    let showsSelectionTint: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if selected, showsSelectionTint {
            content.accessibilityAddTraits(.isSelected).tint(.accentColor)
        } else if selected {
            content.accessibilityAddTraits(.isSelected)
        } else {
            content
        }
    }
}

private struct LUIIconImage: View {
    let source: LUIResolvedIconSource
    let bundle: Bundle?
    var size: CGFloat = 16

    @ViewBuilder
    var body: some View {
        switch source {
        case let .systemName(name):
            Image(systemName: name)
                .resizable()
                .aspectRatio(contentMode: .fit)
        case let .assetName(name):
            Image(name, bundle: bundle)
                .resizable()
                .aspectRatio(contentMode: .fit)
        case let .fontGlyph(family, scalar):
            Text(String(Character(Unicode.Scalar(scalar) ?? Unicode.Scalar(UInt32(0xFFFD))!)))
                .font(.custom(family, size: size))
        case let .svg(data):
            if let svg = SVG(data: data) {
                SVGView(svg: svg).scaledToFit()
            }
        }
    }
}

enum LUITextLinePolicy {
    static func boundsAttachmentScaling(styleClass: String?) -> Bool {
        hasStyle("composer-attachment-label", in: styleClass)
    }
    static func lineLimit(styleClass: String?) -> Int? {
        if hasStyle("single-line", in: styleClass) { return 1 }
        return hasStyle("line-clamp-3", in: styleClass) ? 3 : nil
    }

    static func layoutPriority(styleClass: String?) -> Double {
        hasStyle("single-line", in: styleClass) ? 1.0 : 0.0
    }

    private static func hasStyle(_ target: String, in styleClass: String?) -> Bool {
        guard let styleClass else { return false }
        return styleClass.split(separator: " ").contains { String($0) == target }
    }
}

private struct LUIAttachmentTextScalingModifier: ViewModifier {
    let enabled: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            // Square thumbnails keep their labels inside the tile. The full
            // name remains available on the preview and removal controls.
            content.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else {
            content
        }
    }
}

private struct LUITextView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.luiTextHighlightQuery) private var highlightQuery
    @Environment(\.luiTypography) private var typography

    @ViewBuilder
    var body: some View {
        if model.supportsPress {
            Button {
                try? backend.performPress(node: model.id)
            } label: {
                textContent
                    .font(font)
                    .multilineTextAlignment(textAlignment)
                    .lineLimit(lineLimit)
                    .frame(maxWidth: alignedMaxWidth, alignment: frameAlignment)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(layoutPriority)
                    .modifier(attachmentScaling)
                    .luiTypographyMetrics(typography, baseSize: baseSize)
            }
            .buttonStyle(.plain)
        } else {
            textContent
                .font(font)
                .multilineTextAlignment(textAlignment)
                .lineLimit(lineLimit)
                .frame(maxWidth: alignedMaxWidth, alignment: frameAlignment)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(layoutPriority)
                .modifier(attachmentScaling)
                .luiTypographyMetrics(typography, baseSize: baseSize)
        }
    }

    private var attachmentScaling: LUIAttachmentTextScalingModifier {
        LUIAttachmentTextScalingModifier(enabled: LUITextLinePolicy.boundsAttachmentScaling(
            styleClass: model.derived.styleClass))
    }

    private var textContent: some View {
        LUIQueryableText(model: model, backend: backend) { swiftUIText }
    }

    private var swiftUIText: Text {
        let classes = model.derived.styleClassTokens
        if classes.contains("search-match") {
            return Text(LUITextHighlight.preview(model.text, query: highlightQuery))
                .luiTypography(typography)
        }
        return Text(verbatim: model.text).luiTypography(typography)
    }

    private var lineLimit: Int? {
        LUITextLinePolicy.lineLimit(
            styleClass: model.derived.styleClass
        )
    }

    private var layoutPriority: Double {
        LUITextLinePolicy.layoutPriority(
            styleClass: model.derived.styleClass
        )
    }

    private var isFootnote: Bool {
        model.derived.styleClassTokens.contains("footnote")
    }

    private var font: Font {
        let classes = model.derived.styleClassTokens
        let role = LUIDesignTokens.role(in: classes)
        let style = LUIDesignTokens.textRoles[role] ?? .body
        let semibold = classes.contains("semibold") ||
            style == .subheadline ||
            style == .headline
        let mono = classes.contains("mono") || classes.contains("code")
        var result = Font.system(style, design: mono ? .monospaced : .default)
        if semibold { result = result.weight(.semibold) }
        return typography.font(base: result)
    }

    /// Point size of the style-class font — the base `line-height`
    /// resolves against when a typography override applies.
    private var baseSize: CGFloat {
        if typography.fontSize != nil { return typography.fontSize ?? 17 }
        let classes = model.derived.styleClassTokens
        if classes.contains("display") { return 34 }
        if classes.contains("title") { return 22 }
        if classes.contains("title2") { return 22 }
        if classes.contains("headline") { return 17 }
        if classes.contains("subheadline") { return 15 }
        if classes.contains("caption") { return 12 }
        if isFootnote { return 13 }
        return 17
    }

    private var alignedMaxWidth: CGFloat? {
        model.property(.textAlignment) == nil ? nil : .infinity
    }

    private var textAlignment: TextAlignment {
        switch model.property(.textAlignment)?.stringValue {
        case "center": .center
        case "end": .trailing
        default: .leading
        }
    }

    private var frameAlignment: Alignment {
        switch model.property(.textAlignment)?.stringValue {
        case "center": .center
        case "end": .trailing
        default: .leading
        }
    }
}

enum LUIRowLayoutPolicy {
    static func isFlexibleChild(kind: LUINodeKind?, grow: Double?) -> Bool {
        kind == .spacer || (grow ?? 0) > 0
    }

    static func childLayoutPriority(
        kind: LUINodeKind? = nil,
        grow: Double?,
        styleClass: String?
    ) -> Double {
        // Intrinsic text precedes growers; flexible containers remain last.
        let growing = (grow ?? 0) > 0
        let intrinsicText = kind == .text || kind == .heading || kind == .paragraph
        return max(growing ? 0.5 : (intrinsicText ? 1 : 0),
            LUITextLinePolicy.layoutPriority(styleClass: styleClass))
    }

    static func showsTrailingSpacer(
        main: String?,
        hasGrowingChild: Bool
    ) -> Bool {
        if main == "center" { return !hasGrowingChild }
        return (main == nil || main == "start") && !hasGrowingChild
    }
}

private struct LUIResponsiveContainer: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    let children: [Int]

    var body: some View {
        LUIFlowContainerView(model: model, backend: backend, layout: LUIContainerLayout(model)) { order in
            ForEach(children, id: \.self) { id in
                LUIAnyNodeView(nodeID: id, backend: backend)
                    .equatable()
                    .environment(\.luiAllocatedItem, id)
                    .layoutValue(key: LUIItemSizingKey.self, value: model.childData.layout[id]?.derived.item ?? .init())
                    .zIndex(order[id] ?? 0)
            }
        }
    }
}

private struct LUIRowView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    private var flowChildren: [Int] {
        model.flowChildren.filter { model.childData.layout[$0]?.derived.absoluteInsets == nil }
    }

    var body: some View {
        // Keep one child hierarchy when a query changes the layout policy.
        let responsive = LUIContainerLayout.active(model)
        let layout = responsive ? AnyLayout(LUIContainerLayout(model))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        let childIDs = flowChildren
        let fixHeight = !responsive && cross == "stretch" && model.derived.grow <= 0
            && model.surfaceHeight == nil && model.surfaceMinHeight == nil
        LUIFlowContainerView(model: model, backend: backend, layout: layout) { paintOrder in
            if !responsive && (model.property(.main)?.stringValue == "center" ||
                model.property(.main)?.stringValue == "end") && !hasGrowingChild {
                Spacer(minLength: 0)
            }
            ForEach(Array(childIDs.enumerated()), id: \.element) { index, childID in
                let child = model.childData.layout[childID]
                if !responsive && child?.kind == .spacer {
                    Spacer(minLength: 0)
                } else {
                    LUIAnyNodeView(nodeID: childID, backend: backend)
                        .equatable()
                        .frame(
                            maxWidth: !responsive && (child?.grow ?? 0) > 0
                                ? .infinity : nil,
                            maxHeight: !responsive && cross == "stretch" ? .infinity : nil
                        )
                        .environment(\.luiAllocatedItem, responsive ? childID : nil)
                        .layoutValue(key: LUIItemSizingKey.self, value: child?.derived.item ?? .init())
                        .layoutPriority(responsive ? 0 : LUIRowLayoutPolicy.childLayoutPriority(
                            kind: child?.kind,
                            grow: child?.grow,
                            styleClass: child?.styleClass
                        ))
                        .zIndex(paintOrder[childID] ?? 0)
                }
                if !responsive && model.property(.main)?.stringValue == "space_between" &&
                    index < childIDs.count - 1 {
                    Spacer(minLength: gap)
                }
            }
            if !responsive && LUIRowLayoutPolicy.showsTrailingSpacer(
                main: model.property(.main)?.stringValue,
                hasGrowingChild: hasGrowingChild
            ) {
                Spacer(minLength: 0)
            }
        }
        .fixedSize(horizontal: false, vertical: fixHeight)
    }

    private var hasGrowingChild: Bool {
        flowChildren.contains { childID in
            let child = model.childData.layout[childID]
            return LUIRowLayoutPolicy.isFlexibleChild(
                kind: child?.kind,
                grow: child?.grow
            )
        }
    }

    private var gap: CGFloat { CGFloat(model.property(.gap)?.intValue ?? 0) }
    private var cross: String {
        model.property(.cross)?.stringValue ?? "stretch"
    }
    private var spacing: CGFloat? {
        if model.property(.main)?.stringValue == "space_between" {
            return 0
        }
        return gap
    }
    private var alignment: VerticalAlignment {
        switch cross {
        case "start": .top
        case "end": .bottom
        default: .center
        }
    }
}

enum LUIColumnLayoutPolicy {
    static func fillsAvailableWidth(cross: String?, grow: Double?) -> Bool {
        LUIVerticalContainerPolicy.stretchesCrossAxis(cross) || (grow ?? 0) > 0
    }

    static func showsTrailingSpacer(main: String?, hasGrowingChild: Bool) -> Bool {
        main == "center" && !hasGrowingChild
    }
}

private struct LUIColumnView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    var excludedIDs: [Int] = []

    private var flowChildren: [Int] {
        model.flowChildren.filter {
            !excludedIDs.contains($0) && model.childData.layout[$0]?.derived.absoluteInsets == nil
        }
    }

    var body: some View {
        let responsive = LUIContainerLayout.active(model)
        let layout = responsive ? AnyLayout(LUIContainerLayout(model))
            : AnyLayout(VStackLayout(alignment: alignment, spacing: spacing))
        LUIFlowContainerView(model: model, backend: backend, layout: layout) { paintOrder in
            columnChildren(paintOrder: paintOrder, responsive: responsive)
        }
        .frame(
            maxWidth: !responsive && LUIColumnLayoutPolicy.fillsAvailableWidth(
                cross: cross, grow: model.derived.grow
            ) ? .infinity : nil,
            alignment: frameAlignment
        )
    }

    @ViewBuilder
    private func columnChildren(paintOrder: [Int: Double], responsive: Bool) -> some View {
        let childIDs = flowChildren
        if !responsive && (model.property(.main)?.stringValue == "center" ||
            model.property(.main)?.stringValue == "end") && !hasGrowingChild {
            Spacer(minLength: 0)
        }
        ForEach(Array(childIDs.enumerated()), id: \.element) { index, childID in
            let child = model.childData.layout[childID]
            LUIAnyNodeView(nodeID: childID, backend: backend)
                .equatable()
                .frame(
                    maxWidth: !responsive && LUIVerticalContainerPolicy.stretchesCrossAxis(cross)
                        ? .infinity : nil,
                    maxHeight: !responsive && (child?.grow ?? 0) > 0
                        ? .infinity : nil,
                    alignment: .topLeading
                )
                .environment(\.luiAllocatedItem, responsive ? childID : nil)
                .layoutValue(key: LUIItemSizingKey.self, value: child?.derived.item ?? .init())
                .layoutPriority(
                    !responsive && (child?.grow ?? 0) > 0 ? 1 : 0
                )
                .zIndex(paintOrder[childID] ?? 0)
            if !responsive && model.property(.main)?.stringValue == "space_between" &&
                index < childIDs.count - 1 {
                Spacer(minLength: gap)
            }
        }
        if !responsive && LUIColumnLayoutPolicy.showsTrailingSpacer(
            main: model.property(.main)?.stringValue,
            hasGrowingChild: hasGrowingChild
        ) {
            Spacer(minLength: 0)
        }
    }

    private var hasGrowingChild: Bool {
        flowChildren.contains { childID in
            let child = model.childData.layout[childID]
            return LUIRowLayoutPolicy.isFlexibleChild(
                kind: child?.kind,
                grow: child?.grow
            )
        }
    }

    private var gap: CGFloat { CGFloat(model.property(.gap)?.intValue ?? (model.kind == .card || model.kind == .panel ? 12 : 0)) }
    private var cross: String {
        model.property(.cross)?.stringValue ?? "stretch"
    }
    private var spacing: CGFloat? {
        if model.property(.main)?.stringValue == "space_between" {
            return 0
        }
        return gap
    }
    private var alignment: HorizontalAlignment {
        switch cross {
        case "center": .center
        case "end": .trailing
        default: .leading
        }
    }

    private var frameAlignment: Alignment {
        switch cross {
        case "center": .top
        case "end": .topTrailing
        default: .topLeading
        }
    }
}

/// Flow and positioned children share one sibling paint scope. The public
/// native stack layout still measures and places only the flow children.
private struct LUIFlowContainerView<Flow: Layout, Content: View>: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    let layout: Flow
    @ViewBuilder let content: ([Int: Double]) -> Content
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.luiPositionedChildID) private var positionedChildID

    var body: some View {
        let paintOrder = model.childPaintOrder
        let children = model.flowChildren.filter {
            model.childData.layout[$0]?.derived.absoluteInsets != nil
        }
        let padding = model.property(.padding)?.intValue ?? 0
        let horizontal = model.property(.paddingHorizontal)?.intValue ?? padding
        let vertical = model.property(.paddingVertical)?.intValue ?? padding
        let insets = EdgeInsets(
            top: CGFloat(model.property(.paddingTop)?.intValue ?? vertical),
            leading: CGFloat(model.property(.paddingLeft)?.intValue ?? horizontal),
            bottom: CGFloat(model.property(.paddingBottom)?.intValue ?? vertical),
            trailing: CGFloat(model.property(.paddingRight)?.intValue ?? horizontal))
        let positioned = positionedChildID == model.id ? model.derived.absoluteInsets : nil
        let relative = model.containerRelativeFrame
        LUIPositionedFlowLayout(flow: layout, direction: layoutDirection, padding: insets,
            fillsSurfaceWidth: model.surfaceWidth != nil || model.surfaceMaxWidth != nil
                || positioned?.stretchesWidth == true || relative == "horizontal" || relative == "both",
            fillsSurfaceHeight: model.surfaceHeight != nil || model.surfaceMaxHeight != nil
                || positioned?.stretchesHeight == true || relative == "vertical" || relative == "both",
            minimumWidth: max(0, CGFloat(model.surfaceMinWidth ?? 0) - insets.leading - insets.trailing),
            minimumHeight: max(0, CGFloat(model.surfaceMinHeight ?? 0) - insets.top - insets.bottom)) {
            content(paintOrder)
            ForEach(children, id: \.self) { childID in
                let insets = model.childData.layout[childID]?.derived.absoluteInsets
                LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                    .environment(\.luiPositionedChildID, childID)
                    .layoutValue(key: LUIAbsoluteInsetsKey.self, value: insets)
                    .zIndex(paintOrder[childID] ?? 0)
            }
        }
    }
}

private struct LUIContainerPressModifier: ViewModifier {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    func body(content: Content) -> some View {
        if model.supportsPress &&
            (model.kind == .row || model.kind == .column
             || model.kind == .box || model.kind == .card) {
            content
                .contentShape(Rectangle())
                .onTapGesture {
                    guard model.isEnabled else { return }
                    try? backend.performPress(node: model.id)
                }
        } else {
            content
        }
    }
}

struct LUIListSection: Equatable, Identifiable {
    /// The `list-section` node id when this section is explicit.
    let nodeID: Int?
    let headerID: Int?
    let childIDs: [Int]
    let footerID: Int?

    init(
        nodeID: Int? = nil,
        headerID: Int?,
        childIDs: [Int],
        footerID: Int?
    ) {
        self.nodeID = nodeID
        self.headerID = headerID
        self.childIDs = childIDs
        self.footerID = footerID
    }

    var id: Int { nodeID ?? headerID ?? childIDs.first ?? footerID ?? Int.min }
}

#if os(macOS)
private struct LUIMacGroupedFirstHeaderlessTopInset: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.safeAreaInset(edge: .top, spacing: 0) {
                Color.clear
                    .frame(height: LUIListSurfacePolicy.macGroupedFirstHeaderlessTopInset)
                    .accessibilityHidden(true)
            }
        } else {
            content
        }
    }
}
#endif

enum LUIListSurfacePolicy {
    static let scrollContentBackground: Visibility = .visible
    static let macGroupedHorizontalInset: CGFloat = 16
    static let macGroupedContentInset: CGFloat = 16
    static let macGroupedVerticalInset: CGFloat = 12
    static let macGroupedIconSeparatorInset: CGFloat = 48
    static let macGroupedCornerRadius: CGFloat = 20
    static let macGroupedSeparatorOpacity: CGFloat = 0.87
    static let macGroupedRowHorizontalInsetCorrection: CGFloat = -16
    static let macGroupedHeaderLeadingInset: CGFloat = 0
    static let macGroupedFirstHeaderHeight: CGFloat = 19.15
    static let macGroupedFirstHeaderCenterOffset: CGFloat = -4.1
    static let macGroupedSectionHeaderHeight: CGFloat = 31.57
    static let macGroupedSectionHeaderCenterOffset: CGFloat = 0
    static let macGroupedHeaderlessSectionSpacing: CGFloat = 27
    static let macGroupedFirstHeaderlessTopInset: CGFloat = 19

    static func usesTransparentBackground(listStyle: String?) -> Bool {
        listStyle == "plain"
    }

    static func scrollContentBackgroundVisibility(listStyle: String?, background: Color?) -> Visibility {
        usesTransparentBackground(listStyle: listStyle) || background != nil ? .hidden : scrollContentBackground
    }
}

enum LUIMacGroupedRowPosition {
    case single
    case top
    case middle
    case bottom

    var showsSeparator: Bool {
        self == .top || self == .middle
    }

    var topRadius: CGFloat {
        self == .single || self == .top ? LUIListSurfacePolicy.macGroupedCornerRadius : 0
    }

    var bottomRadius: CGFloat {
        self == .single || self == .bottom ? LUIListSurfacePolicy.macGroupedCornerRadius : 0
    }
}

private struct LUIMacGroupedRowBackground: View {
    let fill: Color
    let position: LUIMacGroupedRowPosition
    let separatorLeadingInset: CGFloat

    var body: some View {
        ZStack(alignment: .bottom) {
            UnevenRoundedRectangle(
                topLeadingRadius: position.topRadius,
                bottomLeadingRadius: position.bottomRadius,
                bottomTrailingRadius: position.bottomRadius,
                topTrailingRadius: position.topRadius,
                style: .continuous
            )
            .fill(fill)
            if position.showsSeparator {
                separator
                    .frame(height: 1)
                    .padding(.leading, separatorLeadingInset)
                    .padding(.trailing, LUIListSurfacePolicy.macGroupedContentInset)
            }
        }
    }

    private var separator: Color {
        #if os(macOS)
        Color(nsColor: .separatorColor).opacity(LUIListSurfacePolicy.macGroupedSeparatorOpacity)
        #else
        Color(uiColor: .separator)
        #endif
    }
}

public struct LUIListSurfacePreferenceKey: PreferenceKey {
    public static let defaultValue = false

    public static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

enum LUIListSectionPolicy {
    /// Explicit `list-section` children each become a section, drawing
    /// header/footer from their section-header/-footer children; runs of
    /// other children group into anonymous sections.
    @MainActor
    static func explicitSections(
        childIDs: [Int],
        model: (Int) -> LUINodeModel?,
        isHeading: (Int) -> Bool,
        isFooter: (Int) -> Bool
    ) -> [LUIListSection] {
        var result: [LUIListSection] = []
        var pending: [Int] = []

        func flush() {
            guard !pending.isEmpty else { return }
            // Runs of plain children still get heading/footnote inference.
            result.append(contentsOf: sections(
                childIDs: pending,
                isHeading: isHeading,
                isFooter: isFooter
            ))
            pending = []
        }

        for childID in childIDs {
            if let node = model(childID), node.kind == .listSection {
                flush()
                let headerID = node.children.first {
                    model($0)?.kind == .listSectionHeader
                }
                let footerID = node.children.first {
                    model($0)?.kind == .listSectionFooter
                }
                result.append(LUIListSection(
                    nodeID: childID,
                    headerID: headerID,
                    childIDs: node.visibleChildren,
                    footerID: footerID
                ))
            } else {
                pending.append(childID)
            }
        }
        flush()
        return result
    }

    static func sections(
        childIDs: [Int],
        isHeading: (Int) -> Bool,
        isFooter: (Int) -> Bool
    ) -> [LUIListSection] {
        var result: [LUIListSection] = []
        var headerID: Int?
        var rows: [Int] = []
        var footerID: Int?

        func appendCurrentSection() {
            guard headerID != nil || !rows.isEmpty || footerID != nil else { return }
            result.append(LUIListSection(
                nodeID: nil,
                headerID: headerID,
                childIDs: rows,
                footerID: footerID
            ))
        }

        for childID in childIDs {
            if isHeading(childID) {
                appendCurrentSection()
                headerID = childID
                rows = []
                footerID = nil
            } else if isFooter(childID), headerID != nil || !rows.isEmpty {
                footerID = childID
                appendCurrentSection()
                headerID = nil
                rows = []
                footerID = nil
            } else {
                rows.append(childID)
            }
        }
        appendCurrentSection()
        return result
    }
}

enum LUIScrollEdgeMetrics {
    static func edges(
        visibleMinY: CGFloat,
        visibleMaxY: CGFloat,
        contentHeight: CGFloat,
        containerHeight: CGFloat,
        bottomInset: CGFloat,
        startThreshold: CGFloat,
        endThreshold: CGFloat
    ) -> (atStart: Bool, atEnd: Bool, isMeasurable: Bool) {
        // Bottom content insets are part of visibleRect even when the pinned
        // overlay visually covers them. Remove that inset before measuring the
        // content distance, matching SwiftUI chat transcript behavior.
        let safeBottom = visibleMaxY - bottomInset
        return (
            atStart: visibleMinY <= startThreshold,
            atEnd: contentHeight - safeBottom <= endThreshold,
            isMeasurable: contentHeight > 1 && containerHeight > 1
        )
    }
}

struct LUIScrollEdgeState: Equatable {
    let atStart: Bool
    let atEnd: Bool
    let isMeasurable: Bool

    @available(iOS 18.0, macOS 15.0, *)
    init(geometry: ScrollGeometry, startThreshold: CGFloat, endThreshold: CGFloat) {
        let edges = LUIScrollEdgeMetrics.edges(
            visibleMinY: geometry.visibleRect.minY,
            visibleMaxY: geometry.visibleRect.maxY,
            contentHeight: geometry.contentSize.height,
            containerHeight: geometry.containerSize.height,
            bottomInset: geometry.contentInsets.bottom,
            startThreshold: startThreshold,
            endThreshold: endThreshold
        )
        atStart = edges.atStart
        atEnd = edges.atEnd
        isMeasurable = edges.isMeasurable
    }
}


@available(iOS 18.0, macOS 15.0, *)
func luiScrollPhaseName(_ phase: ScrollPhase) -> String {
    switch phase {
    case .idle: return "idle"
    case .tracking: return "tracking"
    case .interacting: return "interacting"
    case .decelerating: return "decelerating"
    case .animating: return "animating"
    }
}

struct LUIScrollPhaseTrackingModifier: ViewModifier {
    var startThreshold: CGFloat = 1
    var endThreshold: CGFloat = 1
    var emitEdges: ((LUIScrollEdgeState) -> Void)?
    let emit: (String) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content
                .onScrollPhaseChange { _, phase, context in
                    if let emitEdges {
                        let edges = LUIScrollEdgeState(
                            geometry: context.geometry,
                            startThreshold: startThreshold,
                            endThreshold: endThreshold
                        )
                        if edges.isMeasurable { emitEdges(edges) }
                    }
                    emit(luiScrollPhaseName(phase))
                }
        } else {
            content
        }
    }
}


private final class LUIEndPinnedScrollController {
    var scrollToBottom: (() -> Void)?
}

@available(iOS 18.0, macOS 15.0, *)
private struct LUIEndPinnedScrollPositionModifier: ViewModifier {
    let controller: LUIEndPinnedScrollController

    #if os(iOS)
    @State private var position = ScrollPosition(id: "lui-list-bottom-sentinel", anchor: .bottom)
    #else
    @State private var position = ScrollPosition(edge: .bottom)
    #endif

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onAppear {
                let positionBinding = $position
                controller.scrollToBottom = {
                    #if os(iOS)
                    positionBinding.wrappedValue.scrollTo(id: "lui-list-bottom-sentinel", anchor: .bottom)
                    #else
                    positionBinding.wrappedValue.scrollTo(edge: .bottom)
                    #endif
                }
            }
            .onDisappear {
                controller.scrollToBottom = nil
            }
    }
}

private extension View {
    @ViewBuilder
    func luiEndPinnedScrollPosition(controller: LUIEndPinnedScrollController) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            modifier(LUIEndPinnedScrollPositionModifier(controller: controller))
        } else {
            self
        }
    }
}

struct LUIScrollEdgeTrackingModifier: ViewModifier {
    let enabled: Bool
    let requiresEndBeforeStart: Bool
    let startThreshold: CGFloat
    let endThreshold: CGFloat
    let emit: (LUIScrollEdgeState) -> Void

    @State private var hasReachedEnd = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            if #available(iOS 18.0, macOS 15.0, *) {
                content
                    .onScrollGeometryChange(for: LUIScrollEdgeState.self) { geometry in
                        LUIScrollEdgeState(
                            geometry: geometry,
                            startThreshold: startThreshold,
                            endThreshold: endThreshold
                        )
                    } action: { _, edges in
                        guard edges.isMeasurable else { return }
                        if requiresEndBeforeStart {
                            if edges.atEnd {
                                hasReachedEnd = true
                            }
                            guard hasReachedEnd else { return }
                        }
                        emit(edges)
                    }
            } else {
                content
            }
        } else {
            content
        }
    }
}

private struct LUIPullToRefreshModifier: ViewModifier {
    let enabled: Bool
    let perform: @Sendable () async -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.refreshable(action: perform)
        } else {
            content
        }
    }
}

private struct LUIListRowActivationTagModifier: ViewModifier {
    let rowID: Int
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.tag(rowID)
        } else {
            content
        }
    }
}

private struct LUIListView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.luiSemanticColors) private var semanticColors
    @Environment(\.luiInsideScroll) private var insideScroll

    @State private var handledScrollToken: Int?
    @State private var pendingScrollToken: Int?
    @State private var scrollTask: Task<Void, Never>?
    @State private var rowTracker = LUIListRowTracker()
    @State private var visibleRowIDs = Set<Int>()
    @State private var lastEmittedRange: (Int, Int)?
    @State private var rangeDebounce: Task<Void, Never>?
    @State private var endScrollController = LUIEndPinnedScrollController()
    @State private var primaryActivatedRowID: Int?

    var body: some View {
        Group {
            if insideScroll {
                // A nested scrolling List collapses inside an outer
                // ScrollView; lay rows out statically instead.
                fallbackList
            } else {
                ScrollViewReader { proxy in
                    Group {
                        if model.usesEndPinnedScrollSurface {
                            scrollableFallbackList
                                .modifier(LUIScrollEdgeTrackingModifier(
                                    enabled: model.tracksVisibleRange,
                                    requiresEndBeforeStart: true,
                                    startThreshold: model.scrollStartThreshold,
                                    endThreshold: model.scrollEndThreshold
                                ) { edges in
                                    backend.performScrollEdges(
                                        node: model.id,
                                        atStart: edges.atStart,
                                        atEnd: edges.atEnd
                                    )
                                })
                                .modifier(LUIScrollPhaseTrackingModifier(
                                    startThreshold: model.scrollStartThreshold,
                                    endThreshold: model.scrollEndThreshold,
                                    emitEdges: model.tracksVisibleRange ? { edges in
                                        backend.performScrollEdges(node: model.id, atStart: edges.atStart, atEnd: edges.atEnd)
                                    } : nil
                                ) { phase in
                                    backend.performScrollPhase(node: model.id, phase: phase)
                                })
                        } else {
                            nativeList
                                .modifier(LUIScrollEdgeTrackingModifier(
                                    enabled: model.tracksVisibleRange,
                                    requiresEndBeforeStart: false,
                                    startThreshold: model.scrollStartThreshold,
                                    endThreshold: model.scrollEndThreshold
                                ) { edges in
                                    backend.performScrollEdges(
                                        node: model.id,
                                        atStart: edges.atStart,
                                        atEnd: edges.atEnd
                                    )
                                })
                                .modifier(LUIScrollPhaseTrackingModifier(
                                    startThreshold: model.scrollStartThreshold,
                                    endThreshold: model.scrollEndThreshold,
                                    emitEdges: model.tracksVisibleRange ? { edges in
                                        backend.performScrollEdges(node: model.id, atStart: edges.atStart, atEnd: edges.atEnd)
                                    } : nil
                                ) { phase in
                                    backend.performScrollPhase(node: model.id, phase: phase)
                                })
                        }
                    }
                    .onChange(of: model.scrollToken, initial: true) { _, _ in
                        handleScrollRequest(proxy: proxy)
                    }
                    .onDisappear(perform: cancelPendingScroll)
                }
            }
        }
        .environment(\.luiListRowTracker, listRowTracker)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            rowTracker.updateViewport(frame)
        }
        .onChange(of: flatRowOrder) { _, _ in
            // Row insert/remove/reorder shifts flat positions without any
            // appear/disappear — re-emit so the range stays accurate.
            emitVisibleRange()
        }
    }

    private var listRowTracker: LUIListRowTracker? {
        guard model.tracksVisibleRange else { return nil }
        if rowTracker.onChange == nil {
            rowTracker.onChange = { [self] rowID, isVisible in
                self.rowVisibilityChanged(rowID, isVisible: isVisible)
            }
        }
        return rowTracker
    }

    private var fallbackRows: some View {
        LazyVStack(
            alignment: .leading,
            spacing: CGFloat(model.property(.gap)?.intValue ?? 0)
        ) {
            ForEach(sections) { section in
                if let headerID = section.headerID {
                    fallbackSectionSlot(headerID, isHeader: true)
                }
                rows(section.childIDs)
                if let footerID = section.footerID {
                    fallbackSectionSlot(footerID, isHeader: false)
                }
            }
            if model.usesEndPinnedScrollSurface {
                Color.clear
                    .frame(height: 1 + scrollContentPadding.bottom)
                    .id("lui-list-bottom-sentinel")
            }
        }
        .padding(endPinnedContentPadding)
        #if os(iOS)
        .scrollTargetLayout()
        #endif
    }

    private var endPinnedContentPadding: EdgeInsets {
        guard model.usesEndPinnedScrollSurface else { return EdgeInsets() }
        let padding = scrollContentPadding
        return EdgeInsets(top: padding.top, leading: padding.leading, bottom: 0, trailing: padding.trailing)
    }

    private var scrollContentPadding: EdgeInsets {
        let padding = model.property(.padding)?.intValue ?? 0
        let horizontal = model.property(.paddingHorizontal)?.intValue ?? padding
        let vertical = model.property(.paddingVertical)?.intValue ?? padding
        return EdgeInsets(
            top: CGFloat(model.property(.paddingTop)?.intValue ?? vertical),
            leading: CGFloat(model.property(.paddingLeft)?.intValue ?? horizontal),
            bottom: CGFloat(model.property(.paddingBottom)?.intValue ?? vertical),
            trailing: CGFloat(model.property(.paddingRight)?.intValue ?? horizontal))
    }

    private var scrollableFallbackList: some View {
        ScrollView {
            fallbackRows
        }
        .luiEndPinnedScrollPosition(controller: endScrollController)
        .scrollContentBackground(.hidden)
        .background(LUIListSurfacePolicy.usesTransparentBackground(listStyle: model.listStyle) ? Color.clear : listBackground)
        .modifier(LUIPullToRefreshModifier(enabled: supportsPullToRefresh) {
            await performPullToRefresh()
        })
    }

    private var fallbackList: some View {
        fallbackRows
        .onChange(of: model.scrollToken, initial: true) { _, _ in
            // No scroll surface of its own to scroll on; only tokens not
            // already handled report back.
            if let token = model.scrollToken, handledScrollToken != token {
                handledScrollToken = token
                backend.performScrollCompleted(
                    node: model.id,
                    token: token,
                    outcome: "cancelled"
                )
            }
        }
    }

    // SwiftUI owns the hit area in native row chrome. Route that area through
    // a transient selection without exposing persistent LUI selection state.
    private var primaryRowActivation: Binding<Int?> {
        Binding(
            get: { primaryActivatedRowID },
            set: { rowID in
                guard let rowID else {
                    primaryActivatedRowID = nil
                    return
                }
                primaryActivatedRowID = rowID
                #if os(macOS)
                if NSApp.currentEvent?.type == .leftMouseUp {
                    performPrimaryRowActivation(rowID)
                }
                #endif
                DispatchQueue.main.async {
                    if primaryActivatedRowID == rowID {
                        primaryActivatedRowID = nil
                    }
                }
            }
        )
    }

    private var usesPrimaryRowActivation: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }

    private func primaryRowActivationEnabled(_ row: LUINodeModel) -> Bool {
        usesPrimaryRowActivation && row.isEnabled && (row.supportsPress || row.isTreeItem)
    }

    private func performPrimaryRowActivation(_ rowID: Int) {
        guard let row = backend.model(id: rowID), primaryRowActivationEnabled(row) else { return }
        if row.isTreeItem {
            try? backend.performTreeTap(node: rowID)
        } else {
            try? backend.performPress(node: rowID)
        }
    }

    private var supportsPullToRefresh: Bool {
        model.property(.refreshCompletion) != nil && model.supportsChange
    }

    @MainActor
    private func performPullToRefresh() async {
        let nodeID = model.id
        let initialCompletion = model.property(.refreshCompletion)
        backend.performRefresh(node: nodeID)
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 50_000_000)
            guard let current = backend.model(id: nodeID) else { return }
            if current.property(.refreshCompletion) != initialCompletion { return }
        }
    }

    @ViewBuilder
    private func fallbackSectionSlot(_ id: Int, isHeader: Bool) -> some View {
        if let node = backend.model(id: id) {
            if node.kind == .listSectionHeader || node.kind == .listSectionFooter {
                LUIAnyNodeView(nodeID: id, backend: backend).equatable()
            } else if isHeader {
                Text(verbatim: node.text)
                    .font(.headline)
            } else {
                Text(verbatim: node.text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var nativeList: some View {
        styledList(
            List(selection: primaryRowActivation) {
                ForEach(sections) { section in
                    let sectionModel = section.nodeID.flatMap { backend.model(id: $0) }
                    if macGroupedRows {
                        if section.headerID == nil && section.id != sections.first?.id {
                            groupedHeaderlessSectionSpacer()
                        }
                        if let headerID = section.headerID {
                            groupedHeaderRow(
                                headerID,
                                isFirst: section.id == sections.first?.id
                            )
                        }
                        rows(section.childIDs)
                        if let footerID = section.footerID {
                            groupedFooterRow(footerID)
                        }
                    } else if let headerID = section.headerID,
                       let footerID = section.footerID {
                        Section {
                            rows(section.childIDs)
                        } header: {
                            sectionSlot(headerID, isHeader: true)
                        } footer: {
                            sectionSlot(footerID, isHeader: false)
                        }
                        .modifier(LUIListSectionSeparatorModifier(
                            visibility: macGroupedRows ? "hidden" : sectionModel?.separatorVisibility
                        ))
                    } else if let headerID = section.headerID {
                        Section {
                            rows(section.childIDs)
                        } header: {
                            sectionSlot(headerID, isHeader: true)
                        }
                        .modifier(LUIListSectionSeparatorModifier(
                            visibility: macGroupedRows ? "hidden" : sectionModel?.separatorVisibility
                        ))
                    } else if let footerID = section.footerID {
                        Section {
                            rows(section.childIDs)
                        } footer: {
                            sectionSlot(footerID, isHeader: false)
                        }
                        .modifier(LUIListSectionSeparatorModifier(
                            visibility: macGroupedRows ? "hidden" : sectionModel?.separatorVisibility
                        ))
                    } else if section.nodeID != nil {
                        // An explicit headerless section still needs a real
                        // SwiftUI Section so adjacent groups stay separate.
                        Section {
                            rows(section.childIDs)
                        }
                        .modifier(LUIListSectionSeparatorModifier(
                            visibility: macGroupedRows ? "hidden" : sectionModel?.separatorVisibility
                        ))
                    } else {
                        rows(section.childIDs)
                            .modifier(LUIListSectionSeparatorModifier(
                                visibility: macGroupedRows ? "hidden" : sectionModel?.separatorVisibility
                            ))
                    }
                }
            }

        )
        #if os(macOS)
        .modifier(LUIMacGroupedFirstHeaderlessTopInset(
            enabled: macGroupedRows && sections.first?.headerID == nil
        ))
        #endif
        .modifier(LUIPullToRefreshModifier(enabled: supportsPullToRefresh) {
            await performPullToRefresh()
        })
        .scrollContentBackground(
            LUIListSurfacePolicy.scrollContentBackgroundVisibility(
                listStyle: model.listStyle,
                background: listBackground
            )
        )
        .background(LUIListSurfacePolicy.usesTransparentBackground(listStyle: model.listStyle) ? Color.clear : listBackground)
        .foregroundStyle(.primary)
        .preference(
            key: LUIListSurfacePreferenceKey.self,
            value: semanticColors["background"] == nil
        )
        #if os(iOS)
        .modifier(LUISearchableNodeModifier(model: searchableField, backend: backend))
        #endif
    }

    @ViewBuilder
    private func styledList(_ content: some View) -> some View {
        #if os(iOS)
        switch model.listStyle {
        case "plain":
            content.listStyle(.plain)
        case "inset":
            content.listStyle(.inset)
        default:
            content.listStyle(.insetGrouped)
        }
        #else
        switch model.listStyle {
        case "plain":
            content.listStyle(.plain)
        case "inset-grouped":
            content
                .listStyle(.inset)
                .listRowSeparator(.hidden)
                .listRowSeparatorTint(.clear)
                .listSectionSeparator(.hidden)
                .listSectionSeparatorTint(.clear)
                .padding(.horizontal, LUIListSurfacePolicy.macGroupedHorizontalInset)
        default:
            content.listStyle(.inset)
        }
        #endif
    }

    @ViewBuilder
    private func sectionSlot(_ id: Int, isHeader: Bool) -> some View {
        if let node = backend.model(id: id) {
            if node.kind == .listSectionHeader || node.kind == .listSectionFooter {
                LUIAnyNodeView(nodeID: id, backend: backend).equatable()
            } else if isHeader {
                Text(verbatim: node.text)
            } else {
                Text(verbatim: node.text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var listBackground: Color? {
        LUIThemeColorResolver.color(
            model.property(.background)?.stringValue,
            semanticColors: semanticColors
        ) ?? semanticColors["background"]
    }

    private var searchableField: LUINodeModel? {
        guard !insideScroll,
              let fieldID = LUISearchFieldPlacementPolicy.searchableChildID(
                  of: model,
                  backend: backend
              )
        else { return nil }
        return backend.model(id: fieldID)
    }

    private func groupedHeaderRow(_ id: Int, isFirst: Bool) -> some View {
        sectionSlot(id, isHeader: true)
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, LUIListSurfacePolicy.macGroupedHeaderLeadingInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: isFirst
                ? LUIListSurfacePolicy.macGroupedFirstHeaderHeight
                : LUIListSurfacePolicy.macGroupedSectionHeaderHeight
            )
            .offset(y: isFirst
                ? LUIListSurfacePolicy.macGroupedFirstHeaderCenterOffset
                : LUIListSurfacePolicy.macGroupedSectionHeaderCenterOffset
            )
            .listRowInsets(EdgeInsets(
                top: 0,
                leading: LUIListSurfacePolicy.macGroupedContentInset
                    + LUIListSurfacePolicy.macGroupedRowHorizontalInsetCorrection,
                bottom: 0,
                trailing: LUIListSurfacePolicy.macGroupedContentInset
                    + LUIListSurfacePolicy.macGroupedRowHorizontalInsetCorrection
            ))
            .listRowBackground(Color.clear)
            .modifier(LUIListRowSeparatorModifier(visibility: "hidden"))
    }

    private func groupedHeaderlessSectionSpacer() -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: LUIListSurfacePolicy.macGroupedHeaderlessSectionSpacing)
            .accessibilityHidden(true)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .modifier(LUIListRowSeparatorModifier(visibility: "hidden"))
    }

    private func groupedFooterRow(_ id: Int) -> some View {
        sectionSlot(id, isHeader: false)
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets(
                top: 4,
                leading: LUIListSurfacePolicy.macGroupedContentInset
                    + LUIListSurfacePolicy.macGroupedRowHorizontalInsetCorrection,
                bottom: 4,
                trailing: LUIListSurfacePolicy.macGroupedContentInset
                    + LUIListSurfacePolicy.macGroupedRowHorizontalInsetCorrection
            ))
            .listRowBackground(Color.clear)
            .modifier(LUIListRowSeparatorModifier(visibility: "hidden"))
    }

    @ViewBuilder
    private func rows(_ childIDs: [Int]) -> some View {
        let visibleIDs = childIDs.filter { $0 != searchableField?.id }
        ForEach(visibleIDs, id: \.self) { childID in
            Group {
                if let child = backend.model(id: childID), child.kind == .listItem {
                    LUIListItemView(model: child, backend: backend, isNativeListRow: true)
                        .modifier(LUIFrameReportModifier(nodeID: childID, backend: backend))
                } else {
                    LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                }
            }
            .id(childID)
            .modifier(LUIRowVisibilityModifier(rowID: childID))
            .environment(\.luiIsNativeFormRow, true)
            .modifier(LUIListRowActivationTagModifier(
                rowID: childID,
                enabled: backend.model(id: childID).map(primaryRowActivationEnabled) ?? false
            ))
            .listRowInsets(rowInsets(childID))
            .listRowBackground(rowBackground(childID, visibleIDs: visibleIDs))
            .modifier(LUIListRowSeparatorModifier(
                visibility: macGroupedRows ? "hidden" : backend.model(id: childID)?.separatorVisibility
            ))
        }
    }

    private var macGroupedRows: Bool {
        #if os(macOS)
        return model.listStyle == "inset-grouped"
        #else
        return false
        #endif
    }

    private func rowInsets(_ id: Int) -> EdgeInsets? {
        if let explicit = explicitRowInsets(id) { return explicit }
        guard macGroupedRows else { return nil }
        return EdgeInsets(
            top: LUIListSurfacePolicy.macGroupedVerticalInset,
            leading: LUIListSurfacePolicy.macGroupedContentInset
                + LUIListSurfacePolicy.macGroupedRowHorizontalInsetCorrection,
            bottom: LUIListSurfacePolicy.macGroupedVerticalInset,
            trailing: LUIListSurfacePolicy.macGroupedContentInset
                + LUIListSurfacePolicy.macGroupedRowHorizontalInsetCorrection
        )
    }

    private func explicitRowInsets(_ id: Int) -> EdgeInsets? {
        guard let row = backend.model(id: id) else { return nil }
        let keys: [LUIProperty] = [.padding, .paddingHorizontal, .paddingVertical,
                                   .paddingTop, .paddingBottom, .paddingLeft, .paddingRight]
        guard keys.contains(where: { row.property($0) != nil }) else { return nil }
        let all = row.property(.padding)?.intValue
        let horizontal = row.property(.paddingHorizontal)?.intValue ?? all ?? 20
        let vertical = row.property(.paddingVertical)?.intValue ?? all ?? 8
        return EdgeInsets(top: CGFloat(row.property(.paddingTop)?.intValue ?? vertical),
                          leading: CGFloat(row.property(.paddingLeft)?.intValue ?? horizontal),
                          bottom: CGFloat(row.property(.paddingBottom)?.intValue ?? vertical),
                          trailing: CGFloat(row.property(.paddingRight)?.intValue ?? horizontal))
    }

    @ViewBuilder
    private func rowBackground(_ id: Int, visibleIDs: [Int]) -> some View {
        if macGroupedRows {
            LUIMacGroupedRowBackground(
                fill: rowFillColor(id),
                position: groupedRowPosition(id, visibleIDs: visibleIDs),
                separatorLeadingInset: groupedSeparatorLeadingInset(id)
            )
        } else if LUIListSurfacePolicy.usesTransparentBackground(listStyle: model.listStyle) {
            Color.clear
        } else {
            semanticColors["surface"]
        }
    }

    private func rowFillColor(_ id: Int) -> Color {
        if let row = backend.model(id: id),
           let explicit = LUIThemeColorResolver.color(
               row.property(.background)?.stringValue,
               semanticColors: semanticColors
           ) {
            return explicit
        }
        return semanticColors["surface"] ?? Color.clear
    }

    private func groupedRowPosition(_ id: Int, visibleIDs: [Int]) -> LUIMacGroupedRowPosition {
        guard visibleIDs.count > 1 else { return .single }
        if id == visibleIDs.first { return .top }
        if id == visibleIDs.last { return .bottom }
        return .middle
    }

    private func groupedSeparatorLeadingInset(_ id: Int) -> CGFloat {
        guard let row = backend.model(id: id), rowHasLeadingIcon(row) else {
            return LUIListSurfacePolicy.macGroupedContentInset
        }
        return LUIListSurfacePolicy.macGroupedIconSeparatorInset
    }

    private func rowHasLeadingIcon(_ row: LUINodeModel, depth: Int = 0) -> Bool {
        if !row.buttonIconName.isEmpty { return true }
        guard depth < 4, let firstID = row.visibleChildren.first,
              let first = backend.model(id: firstID) else { return false }
        if first.kind == .icon { return true }
        switch first.kind {
        case .row, .column, .box:
            return rowHasLeadingIcon(first, depth: depth + 1)
        default:
            return false
        }
    }

    private var sections: [LUIListSection] {
        let childIDs = model.visibleChildren.filter { childID in
            childID != searchableField?.id
        }
        if childIDs.contains(where: {
            model.childData.layout[$0]?.kind == .listSection
        }) {
            return LUIListSectionPolicy.explicitSections(
                childIDs: childIDs,
                model: { backend.model(id: $0) },
                isHeading: isHeading,
                isFooter: isFooter
            )
        }
        return LUIListSectionPolicy.sections(
            childIDs: childIDs,
            isHeading: isHeading,
            isFooter: isFooter
        )
    }

    private func isHeading(_ childID: Int) -> Bool {
        model.childData.layout[childID]?.kind == .heading
    }

    private func isFooter(_ childID: Int) -> Bool {
        guard let child = model.childData.layout[childID], child.kind == .text else {
            return false
        }
        return child.styleClassTokens.contains("footnote")
    }

    /// Row ids in flat payload order across sections; nested rows of
    /// expanded disclosure items count in place.
    private var flatRowOrder: [Int] {
        var order: [Int] = []
        for section in sections {
            collectRows(section.childIDs, into: &order)
        }
        return order
    }

    private func collectRows(_ ids: [Int], into order: inout [Int]) {
        for id in ids {
            guard let node = backend.model(id: id) else { continue }
            order.append(id)
            if node.kind == .listItem, node.isExpanded == true {
                collectRows(
                    node.visibleChildren.filter {
                        backend.model(id: $0)?.kind == .listItem
                    },
                    into: &order
                )
            }
        }
    }

    private var scrollAnchorPoint: UnitPoint? {
        switch model.scrollAnchor {
        case "top": .top
        case "center": .center
        case "bottom": .bottom
        default: nil
        }
    }

    private func rowID(forKey key: String) -> Int? {
        if let row = flatRowOrder.first(where: {
            backend.model(id: $0)?.rowKey == key
        }) {
            return row
        }
        // A section key targets that section's first row.
        for section in sections {
            guard let nodeID = section.nodeID,
                  backend.model(id: nodeID)?.rowKey == key else { continue }
            return section.childIDs.first
        }
        return nil
    }

    private func handleScrollRequest(proxy: ScrollViewProxy) {
        guard let token = model.scrollToken, handledScrollToken != token else {
            return
        }
        handledScrollToken = token
        if let pending = pendingScrollToken {
            backend.performScrollCompleted(
                node: model.id,
                token: pending,
                outcome: "superseded"
            )
            pendingScrollToken = nil
            scrollTask?.cancel()
        }
        guard let target = model.scrollTarget, !target.isEmpty,
              let rowID = rowID(forKey: target) else {
            backend.performScrollCompleted(
                node: model.id,
                token: token,
                outcome: "missing-target"
            )
            return
        }
        let anchor = scrollAnchorPoint
        let scrollsToEnd = anchor == .bottom && rowID == flatRowOrder.last
        func performScroll() {
            if scrollsToEnd {
                if let scrollToBottom = endScrollController.scrollToBottom {
                    scrollToBottom()
                } else {
                    proxy.scrollTo("lui-list-bottom-sentinel", anchor: .bottom)
                }
            } else {
                proxy.scrollTo(rowID, anchor: anchor)
            }
        }
        pendingScrollToken = token
        scrollTask = Task { @MainActor in
            if model.scrollAnimated {
                withAnimation { performScroll() }
            } else {
                performScroll()
            }
            // Let the scroll animation/layout pass settle, then correct the
            // anchor once more: rich rows can finish measuring after the first
            // scroll and leave their trailing edge outside the viewport.
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            if model.scrollAnimated {
                withAnimation { performScroll() }
            } else {
                performScroll()
            }
            pendingScrollToken = nil
            backend.performScrollCompleted(
                node: model.id,
                token: token,
                outcome: "succeeded"
            )
        }
    }

    private func cancelPendingScroll() {
        scrollTask?.cancel()
        if let pending = pendingScrollToken {
            pendingScrollToken = nil
            backend.performScrollCompleted(
                node: model.id,
                token: pending,
                outcome: "cancelled"
            )
        }
    }

    private func rowVisibilityChanged(_ rowID: Int, isVisible: Bool) {
        if isVisible {
            visibleRowIDs.insert(rowID)
        } else {
            visibleRowIDs.remove(rowID)
        }
        rangeDebounce?.cancel()
        rangeDebounce = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            emitVisibleRange()
        }
    }

    /// `last` is exclusive, matching the flat position convention.
    private func emitVisibleRange() {
        var positions: [Int] = []
        for (index, rowID) in flatRowOrder.enumerated()
        where visibleRowIDs.contains(rowID) {
            positions.append(index)
        }
        let range = positions.isEmpty
            ? (0, -1)
            : (positions.min() ?? 0, positions.max() ?? 0)
        if let previous = lastEmittedRange, previous == range { return }
        lastEmittedRange = range
        backend.performVisibleRange(
            node: model.id,
            first: range.0,
            last: range.1
        )
    }
}

private struct LUIListRowSeparatorModifier: ViewModifier {
    let visibility: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        switch visibility {
        case "hidden":
            content
                .listRowSeparator(.hidden, edges: .top)
                .listRowSeparator(.hidden, edges: .bottom)
                .listRowSeparatorTint(.clear)
        case "visible":
            content.listRowSeparator(.visible)
        default:
            content
        }
    }
}

private struct LUIListSectionSeparatorModifier: ViewModifier {
    let visibility: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        switch visibility {
        case "hidden":
            content
                .listSectionSeparator(.hidden, edges: .top)
                .listSectionSeparator(.hidden, edges: .bottom)
                .listSectionSeparatorTint(.clear)
        case "visible":
            content.listSectionSeparator(.visible)
        default:
            content
        }
    }
}

// Only cheap integer identities are enumerated by SwiftUI. Row descriptors
// (and their child-model lookups) are resolved only for materialized slots.
// The editor keeps one identity when a split moves it to a neighboring row.
struct LUIVirtualRowIndices: RandomAccessCollection {
    struct Slot {
        let position: Int
        let id: Int
    }
    let count: Int
    let editor: (position: Int, source: Int)?
    var startIndex: Int { 0 }
    var endIndex: Int { count }
    subscript(position: Int) -> Slot {
        Slot(position: position, id: position == editor?.position ? -(editor!.source + 1) : position)
    }
}

private struct LUIVirtualListView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @State private var appliedScrollKey: String?
    @Environment(\.luiMinimumScrollViewport) private var minimumScrollViewport
    @State private var unobscuredFrame: CGRect?
    @State private var visibleHeight: CGFloat?
    @State private var layoutWidth: CGFloat?
    @State private var titleTracker = LUIScrollSectionTitleTracker()
    @State private var windowTracker = LUIVirtualWindowTracker()
    @State private var firstSectionSizes: [SlotID: CGSize] = [:]
    @State private var rowFrames = LUIVirtualRowFrames()
    @State private var pinnedFrame: SlotFrame?
    @State private var pinnedSize: PinnedSize?
    @State private var handledTypedScrollToken: Int?
    @State private var pendingTypedScrollToken: Int?
    @State private var typedScrollTask: Task<Void, Never>?

    private struct ContentSpace: Hashable { let nodeID: Int }
    private struct SlotFrame: Equatable { let id: SlotID; let frame: CGRect }
    private struct PinnedSize: Equatable { let id: SlotID; let height: CGFloat }

    private var unobscuredHeight: CGFloat? { unobscuredFrame?.height }

    private var firstSectionViewportHeight: CGFloat? {
        guard let frame = unobscuredFrame else { return nil }
        guard let viewport = minimumScrollViewport else { return frame.height }
        return max(0, viewport.maxY - max(frame.minY, viewport.minY))
    }

    var body: some View {
        #if os(iOS)
        LUIVirtualViewportWidth {
            scrollBody(layoutWidth: layoutWidth)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { layoutWidth = $0 }
        #else
        scrollBody(layoutWidth: nil)
        #endif
    }

    private func scrollBody(layoutWidth: CGFloat?) -> some View {
        let rows = sectionRows(layoutWidth: layoutWidth)
        let editor = rows.editor
        let request = scrollRequest(in: rows)
        let contentSpace = ContentSpace(nodeID: model.id)
        return ScrollViewReader { proxy in
            ScrollView {
                virtualStack(rows, contentSpace: contentSpace, request: request, using: proxy)
                .coordinateSpace(name: contentSpace)
                .background {
                    #if os(iOS)
                    if let first = rows.segments.first(where: { $0.window != nil }), let window = first.window, window.count > 0 {
                        LUIVirtualScrollTopBridge(prepared: window.start == 0) {
                            backend.performVisibleRange(node: first.source, first: 0, last: min(31, window.count - 1))
                        }
                        .frame(width: 0, height: 0)
                    }
                    #endif
                }
                .overlay(alignment: .topLeading) {
                    if let editor {
                        let row = rows[editor.position]
                        let frame = pinnedFrame?.id == row.id ? pinnedFrame?.frame : rowFrames.frames[row.id]
                        if row.nodeID != nil, let frame {
                            // A focused native control cannot live inside a lazy
                            // slot: offscreen eviction removes it from the window
                            // and resigns first responder. Keep one real row in
                            // this persistent overlay, reserving its slot above.
                            virtualRow(row)
                                .fixedSize(horizontal: false, vertical: true)
                                .onGeometryChange(for: PinnedSize.self) {
                                    PinnedSize(id: row.id, height: $0.size.height)
                                } action: { size in
                                    if pinnedSize != size { pinnedSize = size }
                                }
                                .offset(y: frame.minY)
                                .id(editor.source)
                        }
                    }
                }
                .environment(\.luiUnobscuredScrollHeight, unobscuredHeight)
            }
            .modifier(LUIScrollEdgeTrackingModifier(
                enabled: model.tracksVisibleRange,
                requiresEndBeforeStart: model.usesEndPinnedScrollSurface,
                startThreshold: model.scrollStartThreshold,
                endThreshold: model.scrollEndThreshold
            ) { edges in
                backend.performScrollEdges(
                    node: model.id,
                    atStart: edges.atStart,
                    atEnd: edges.atEnd
                )
            })
            .modifier(LUIScrollPhaseTrackingModifier(
                startThreshold: model.scrollStartThreshold,
                endThreshold: model.scrollEndThreshold,
                emitEdges: model.tracksVisibleRange ? { edges in
                    backend.performScrollEdges(node: model.id, atStart: edges.atStart, atEnd: edges.atEnd)
                } : nil
            ) { phase in
                backend.performScrollPhase(node: model.id, phase: phase)
            })
            .onAppear {
                if !rows.usesMeasuredStack, let request {
                    revealTarget(request, id: rows.scrollID(at: request.position), using: proxy)
                }
            }
            .onChange(of: request) { _, request in
                if !rows.usesMeasuredStack, let request {
                    revealTarget(request, id: rows.scrollID(at: request.position), using: proxy)
                }
            }
            .onChange(of: model.scrollToken, initial: true) { _, _ in
                handleTypedScrollRequest(rows: rows, proxy: proxy)
            }
            .onDisappear(perform: cancelPendingTypedScroll)
            // This measurement already excludes the safe area and keyboard.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visibleHeight = $0 }
            .coordinateSpace(name: titleCoordinateSpace)
            .environment(\.luiScrollHeadingContext, tracksSectionTitles
                ? LUIScrollHeadingContext(coordinateSpace: titleCoordinateSpace, tracker: titleTracker) : nil)
            .environment(\.luiInsideScroll, true)
            .background {
                LUIScrollSectionTitleEmitter(tracker: titleTracker,
                                             isActive: tracksSectionTitles && model.isSelected)
            }
            .background {
                GeometryReader { _ in
                    // Minimum-height content uses the viewport before keyboard avoidance.
                    Color.clear
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            unobscuredFrame = frame
                        }
                }
                .ignoresSafeArea(.keyboard, edges: .bottom)
            }
        }
    }

    @ViewBuilder private func virtualStack(_ rows: SectionRows, contentSpace: ContentSpace,
                                           request: ScrollRequest?, using proxy: ScrollViewProxy) -> some View {
        let gap = CGFloat(model.property(.gap)?.intValue ?? 0)
        #if os(iOS)
        if rows.usesMeasuredStack {
            // The backend already materializes a bounded row window. LazyVStack
            // estimates that window a second time as rich rows enter the viewport.
            // Lay out the materialized rows and represent each cold span by one spacer.
            VStack(alignment: .leading, spacing: gap) {
                ForEach(rows.stackSlots(measurements: rowFrames, gap: gap,
                                        target: request?.position)) { item in
                    switch item {
                    case let .row(slot, id):
                        stackRow(slot, rows: rows, contentSpace: contentSpace)
                            .id(id)
                            .modifier(LUIVirtualScrollTargetLayout(
                                request: request?.position == slot.position ? request : nil,
                                reveal: { revealTarget($0, id: id, using: proxy) }))
                    case let .band(band):
                        LUIVirtualListBandView(band: band, backend: backend, tracker: windowTracker,
                            coordinateSpace: titleCoordinateSpace, viewportHeight: unobscuredHeight ?? 600)
                    case let .target(_, band):
                        LUIVirtualListBandView(band: band, backend: backend, tracker: windowTracker,
                            coordinateSpace: titleCoordinateSpace, viewportHeight: unobscuredHeight ?? 600)
                            .id(item.id)
                            .modifier(LUIVirtualScrollTargetLayout(request: request,
                                reveal: { revealTarget($0, id: item.id, using: proxy) }))
                    }
                }
            }
            .environment(\.luiVirtualAppearanceViewport,
                LUIVirtualAppearanceViewport(space: titleCoordinateSpace, height: visibleHeight))
        } else {
            lazyStack(rows, contentSpace: contentSpace, gap: gap)
        }
        #else
        lazyStack(rows, contentSpace: contentSpace, gap: gap)
        #endif
    }

    private func lazyStack(_ rows: SectionRows, contentSpace: ContentSpace, gap: CGFloat) -> some View {
        LazyVStack(alignment: .leading, spacing: gap) {
            ForEach(LUIVirtualRowIndices(count: rows.endIndex, editor: rows.editor), id: \.id) { slot in
                stackRow(slot, rows: rows, contentSpace: contentSpace).id(slot.id)
            }
            if model.usesEndPinnedScrollSurface {
                Color.clear
                    .frame(height: 0)
                    .id("lui-virtual-bottom-sentinel")
            }
        }
    }

    private func stackRow(_ slot: LUIVirtualRowIndices.Slot, rows: SectionRows, contentSpace: ContentSpace) -> some View {
        let row = rows[slot.position]
        let isEditor = slot.position == rows.editor?.position
        return VStack(alignment: .leading, spacing: 0) {
            if isEditor {
                Color.clear.frame(height: pinnedSize?.id == row.id ? pinnedSize!.height
                    : rowFrames.frames[row.id]?.height ?? row.estimatedHeight)
            } else {
                virtualRow(row)
            }
        }
        .frame(minHeight: row.minimumHeight, alignment: .topLeading)
        .onGeometryChange(for: SlotFrame.self) {
            SlotFrame(id: row.id, frame: $0.frame(in: .named(contentSpace)))
        } action: { frame in
            rowFrames.frames[frame.id] = frame.frame
            if isEditor, pinnedFrame != frame { pinnedFrame = frame }
        }
    }

    @ViewBuilder private func virtualRow(_ row: SectionRow) -> some View {
        let content = LUIVirtualListRow(row: row, backend: backend,
            tracker: windowTracker, coordinateSpace: titleCoordinateSpace,
            viewportHeight: unobscuredHeight ?? 600, contentWidth: row.layoutWidth,
            onMeasure: { id, size, tracksSectionHeight in
                #if os(iOS)
                rowFrames.measure(size, for: id)
                #endif
                if tracksSectionHeight, firstSectionSizes[id] != size { firstSectionSizes[id] = size }
            })
        if tracksSectionTitles {
            content.modifier(LUIScrollSectionFrameModifier(
                index: row.index, title: row.title,
                coordinateSpace: titleCoordinateSpace,
                onVisibilityChange: { index, title in
                    titleTracker.update(index: index, title: title, startsSection: row.startsSection)
                }
            ))
        } else { content }
    }

    private struct ScrollRequest: Equatable {
        let key: String
        let position: Int
    }

    private struct LUIVirtualScrollTargetLayout: ViewModifier {
        let request: ScrollRequest?
        let reveal: (ScrollRequest) -> Void

        func body(content: Content) -> some View {
            content.onGeometryChange(for: ScrollRequest?.self) { _ in request } action: { request in
                if let request { reveal(request) }
            }
        }
    }

    private func scrollRequest(in rows: SectionRows) -> ScrollRequest? {
        for segment in rows.segments {
            let sourceID = segment.source
            guard let source = backend.model(id: sourceID),
                  let encoded = source.property(.dataAttrs)?.stringValue else { continue }
            var attributes: [String: String] = [:]
            for record in encoded.split(separator: "\u{1e}") {
                let pair = record.split(separator: "\u{1f}", maxSplits: 1)
                if pair.count == 2 { attributes[String(pair[0])] = String(pair[1]) }
            }
            if let key = attributes["data-scroll-key"],
               let index = attributes["data-scroll-index"].flatMap(Int.init), (0..<segment.count).contains(index) {
                return ScrollRequest(key: key, position: segment.base + index)
            }
        }
        return nil
    }

    private func revealTarget<ID: Hashable>(_ request: ScrollRequest, id: ID, using proxy: ScrollViewProxy) {
        guard appliedScrollKey != request.key else { return }
        proxy.scrollTo(id, anchor: .top)
        appliedScrollKey = request.key
    }

    private var typedScrollAnchorPoint: UnitPoint? {
        switch model.scrollAnchor {
        case "top": .top
        case "center": .center
        case "bottom": .bottom
        default: nil
        }
    }

    private func typedScrollPosition(forKey key: String, in rows: SectionRows) -> Int? {
        for segment in rows.segments {
            guard let window = segment.window else {
                if backend.model(id: segment.source)?.rowKey == key { return segment.base }
                continue
            }
            for (childOffset, childID) in segment.children.enumerated() {
                guard backend.model(id: childID)?.rowKey == key else { continue }
                let offset: Int
                if childOffset < window.length {
                    offset = window.start + childOffset
                } else if let pinned = window.pinnedIndex {
                    offset = pinned
                } else {
                    continue
                }
                return segment.base + offset
            }
        }
        return nil
    }

    private func handleTypedScrollRequest(rows: SectionRows, proxy: ScrollViewProxy) {
        guard let token = model.scrollToken, handledTypedScrollToken != token else { return }
        handledTypedScrollToken = token
        if let pending = pendingTypedScrollToken {
            backend.performScrollCompleted(node: model.id, token: pending, outcome: "superseded")
            pendingTypedScrollToken = nil
            typedScrollTask?.cancel()
        }
        guard let target = model.scrollTarget, !target.isEmpty,
              let position = typedScrollPosition(forKey: target, in: rows) else {
            backend.performScrollCompleted(node: model.id, token: token, outcome: "missing-target")
            return
        }
        let anchor = typedScrollAnchorPoint
        let scrollsToEnd = anchor == .bottom && position == rows.endIndex - 1
        func performScroll() {
            if scrollsToEnd {
                proxy.scrollTo("lui-virtual-bottom-sentinel", anchor: .bottom)
            } else {
                proxy.scrollTo(rows.scrollID(at: position), anchor: anchor)
            }
        }
        pendingTypedScrollToken = token
        typedScrollTask = Task { @MainActor in
            if model.scrollAnimated {
                withAnimation { performScroll() }
            } else {
                performScroll()
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            if model.scrollAnimated {
                withAnimation { performScroll() }
            } else {
                performScroll()
            }
            pendingTypedScrollToken = nil
            backend.performScrollCompleted(node: model.id, token: token, outcome: "succeeded")
        }
    }

    private func cancelPendingTypedScroll() {
        typedScrollTask?.cancel()
        if let pending = pendingTypedScrollToken {
            pendingTypedScrollToken = nil
            backend.performScrollCompleted(node: model.id, token: pending, outcome: "cancelled")
        }
    }

    private var tracksSectionTitles: Bool {
        model.derived.styleClassTokens.contains("scroll-section-titles")
    }

    private var titleCoordinateSpace: LUIScrollTitleCoordinateSpace {
        LUIScrollTitleCoordinateSpace(nodeID: model.id)
    }

    struct SlotID: Hashable {
        let source: Int
        let offset: Int
    }

    struct SectionRow {
        let id: SlotID
        let nodeID: Int?
        let index: Int
        let title: String?
        var startsSection = false
        let estimatedHeight: CGFloat
        let tracksSectionHeight: Bool
        let layoutWidth: CGFloat?
        var minimumHeight: CGFloat = 0
    }

    // Random access keeps metadata lookup lazy too: a 10k-row collection
    // must not allocate 10k strings and row descriptors on every viewport update.
    struct SectionRows: RandomAccessCollection {
        struct Segment {
            let source: Int
            let base: Int
            let count: Int
            let window: LUIVirtualWindow?
            let children: [Int]
            let title: String?
            let startsSection: Bool
            let lastSectionRowMinimumHeight: CGFloat
            let tracksSectionHeight: Bool
            let titles: [Int: String]
        }
        let segments: [Segment]
        let endIndex: Int
        let firstSectionHeights: [SlotID: CGFloat]
        let layoutWidth: CGFloat?

        var usesMeasuredStack: Bool {
            #if os(iOS)
            segments.contains { $0.window != nil }
            #else
            false
            #endif
        }

        func scrollID(at position: Int) -> Int {
            LUIVirtualRowIndices(count: endIndex, editor: editor)[position].id
        }

        #if os(iOS)
        func stackSlots(measurements: LUIVirtualRowFrames, gap: CGFloat,
                        target: Int?) -> [LUIVirtualListSlot] {
            var slots: [LUIVirtualListSlot] = []
            let editor = self.editor
            let indices = LUIVirtualRowIndices(count: endIndex, editor: editor)
            func rowSlot(_ position: Int) -> LUIVirtualListSlot {
                let slot = indices[position]
                // Edits can move every following row. Keep its native view identity
                // while the measurement and visible-range bookkeeping follow its slot.
                if position != editor?.position, let nodeID = self[position].nodeID {
                    return .row(slot, .node(nodeID))
                }
                return .row(slot, .row(slot.id))
            }
            for segment in segments {
                guard let window = segment.window else {
                    slots.append(rowSlot(segment.base))
                    continue
                }
                let start = Swift.min(window.start, window.count)
                let end = Swift.min(start + window.length, window.count)
                let extents = measurements.extents(for: segment.source, window: window, width: layoutWidth, gap: gap,
                    firstSectionMinimum: segment.lastSectionRowMinimumHeight)
                func band(_ range: Range<Int>) -> LUIVirtualListBand {
                    LUIVirtualListBand(source: segment.source, indices: range, extents: extents)
                }
                func appendSpan(_ lower: Int, _ upper: Int) {
                    guard lower < upper else { return }
                    slots.append(.band(band(lower..<upper)))
                }
                func appendBand(_ lower: Int, _ upper: Int) {
                    if let target, (lower..<upper).contains(target - segment.base) {
                        let index = target - segment.base
                        appendSpan(lower, index)
                        slots.append(.target(indices[target], band(index..<(index + 1))))
                        appendSpan(index + 1, upper)
                    } else {
                        appendSpan(lower, upper)
                    }
                }
                if let pinned = window.pinnedIndex, pinned < start {
                    appendBand(0, pinned)
                    slots.append(rowSlot(segment.base + pinned))
                    appendBand(pinned + 1, start)
                } else {
                    appendBand(0, start)
                }
                for index in start..<end {
                    slots.append(rowSlot(segment.base + index))
                }
                if let pinned = window.pinnedIndex, pinned >= end {
                    appendBand(end, pinned)
                    slots.append(rowSlot(segment.base + pinned))
                    appendBand(pinned + 1, window.count)
                } else {
                    appendBand(end, window.count)
                }
            }
            return slots
        }
        #endif

        var startIndex: Int { 0 }
        var editor: (position: Int, source: Int)? {
            for segment in segments {
                if let window = segment.window, let index = window.pinnedIndex {
                    return (segment.base + index, segment.source)
                }
            }
            return nil
        }
        subscript(index: Int) -> SectionRow {
            let segment = segments.first { index >= $0.base && index < $0.base + $0.count }!
            let offset = index - segment.base
            if let window = segment.window {
                let childOffset: Int
                if offset >= window.start, offset < window.start + window.length {
                    childOffset = offset - window.start
                } else if offset == window.pinnedIndex {
                    // The focused row stays mounted after the bounded window.
                    childOffset = window.length
                } else {
                    childOffset = -1
                }
                return SectionRow(id: SlotID(source: segment.source, offset: offset),
                    nodeID: segment.children.indices.contains(childOffset) ? segment.children[childOffset] : nil,
                    index: index,
                    title: window.sectionTitle(at: offset)
                        ?? (segment.children.indices.contains(childOffset) ? segment.titles[segment.children[childOffset]] : nil)
                        ?? segment.title,
                    startsSection: window.sectionTitles.contains(where: { $0.index == offset }),
                    estimatedHeight: firstSectionHeights[SlotID(source: segment.source, offset: offset)] ?? window.extent,
                    tracksSectionHeight: segment.tracksSectionHeight && offset < window.firstSectionCount,
                    layoutWidth: layoutWidth,
                    minimumHeight: offset == window.firstSectionCount - 1 ? segment.lastSectionRowMinimumHeight : 0)
            }
            return SectionRow(id: SlotID(source: segment.source, offset: -1),
                nodeID: segment.source,
                index: index, title: segment.title, startsSection: segment.startsSection, estimatedHeight: 0,
                tracksSectionHeight: false, layoutWidth: layoutWidth)
        }
    }

    private var configuredItemExtent: Double? {
        if let typed = model.property(.itemExtent)?.doubleValue { return typed }
        guard let encoded = model.property(.dataAttrs)?.stringValue else { return nil }
        for record in encoded.split(separator: "\u{1e}") {
            let pair = record.split(separator: "\u{1f}", maxSplits: 1)
            if pair.count == 2, pair[0] == "data-item-extent",
               let extent = Double(pair[1]), extent.isFinite, extent > 0 { return extent }
        }
        return nil
    }

    private func sectionRows(layoutWidth: CGFloat?) -> SectionRows {
        let itemExtent = configuredItemExtent
        let firstSectionHeights = firstSectionSizes.compactMapValues { size in
            LUIVirtualRowFrames.matchesWidth(size.width, layoutWidth) ? size.height : nil
        }
        let titles = model.childData.sectionTitles ?? [:]
        var segments: [SectionRows.Segment] = []
        var total = 0
        var inheritedTitle: String?
        for id in model.visibleChildren {
            let source = backend.model(id: id)
            let window = LUIVirtualWindow(source?.property(.dataAttrs)?.stringValue,
                                          itemExtent: itemExtent)
            var minimumHeight: CGFloat = 0
            var tracksHeight = false
            if let window, window.firstSectionCount > 0,
               window.firstSectionCount <= Int((firstSectionViewportHeight ?? 600) / 16) + 1 {
                tracksHeight = true
                let measured = (0..<(window.firstSectionCount - 1)).reduce(CGFloat(0)) { height, index in
                    height + (firstSectionHeights[SlotID(source: id, offset: index)] ?? window.extent)
                }
                let gaps = CGFloat(model.property(.gap)?.intValue ?? 0) * CGFloat(window.firstSectionCount - 1)
                minimumHeight = max(0, (firstSectionViewportHeight ?? 0) - window.firstSectionInset - measured - gaps)
            }
            let count = window?.count ?? 1
            let startsSection = titles[id] != nil && titles[id] != inheritedTitle
            if let title = titles[id] { inheritedTitle = title }
            segments.append(SectionRows.Segment(source: id, base: total, count: count,
                window: window, children: window == nil ? [] : (source?.visibleChildren ?? []),
                title: inheritedTitle, startsSection: startsSection, lastSectionRowMinimumHeight: minimumHeight, tracksSectionHeight: tracksHeight,
                titles: source?.childData.sectionTitles ?? [:]))
            total += count
        }
        return SectionRows(segments: segments, endIndex: total, firstSectionHeights: firstSectionHeights,
            layoutWidth: layoutWidth)
    }

}

#if os(iOS)
// Rows may overflow the horizontal proposal. Keep that overflow out of the
// viewport width without changing the scroll view's vertical measurement.
private struct LUIVirtualViewportWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let scroll = subviews.first else { return .zero }
        let size = scroll.sizeThatFits(proposal)
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? size.width
        return CGSize(width: width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
    }
}
#endif

private final class LUIVirtualRowFrames {
    var frames: [LUIVirtualListView.SlotID: CGRect] = [:]

    static func matchesWidth(_ measured: CGFloat, _ available: CGFloat?) -> Bool {
        available.map { abs($0 - measured) < 0.5 } ?? true
    }

    #if os(iOS)
    private struct Measurements {
        var sizes: [Int: CGSize] = [:]
        var extents = LUISparseRowExtents()
        var width: CGFloat?
        var minimumRow: Int?
        var minimum: CGFloat = 0

        mutating func measure(_ size: CGSize, index: Int) {
            sizes[index] = size
            guard LUIVirtualRowFrames.matchesWidth(size.width, width) else { return }
            extents.measure(index, height: max(size.height, index == minimumRow ? minimum : 0))
        }
    }
    private var measurements: [Int: Measurements] = [:]

    func measure(_ size: CGSize, for slot: LUIVirtualListView.SlotID) {
        guard slot.offset >= 0 else { return }
        measurements[slot.source, default: Measurements()].measure(size, index: slot.offset)
    }

    func extents(for source: Int, window: LUIVirtualWindow, width: CGFloat?, gap: CGFloat,
                 firstSectionMinimum: CGFloat) -> LUISparseRowExtents {
        var current = measurements[source] ?? Measurements()
        let minimumRow = window.firstSectionCount > 0 ? window.firstSectionCount - 1 : nil
        let old = current.extents
        if old.count != window.count || old.estimate != window.extent || old.gap != gap
            || current.width != width || current.minimumRow != minimumRow || current.minimum != firstSectionMinimum {
            current.extents = LUISparseRowExtents(count: window.count, estimate: window.extent, gap: gap)
            current.width = width
            current.minimumRow = minimumRow
            current.minimum = firstSectionMinimum
            for (index, size) in current.sizes where index != minimumRow && Self.matchesWidth(size.width, width) {
                current.extents.measure(index, height: size.height)
            }
            if let minimumRow {
                let intrinsic = current.sizes[minimumRow].flatMap {
                    Self.matchesWidth($0.width, width) ? $0.height : nil
                } ?? window.extent
                current.extents.measure(minimumRow, height: max(intrinsic, firstSectionMinimum))
            }
            measurements[source] = current
        }
        return current.extents
    }
    #endif
}

#if os(iOS)
private enum LUIVirtualListSlot: Identifiable {
    enum ID: Hashable {
        case row(Int)
        case node(Int)
        case band(Int, Range<Int>)
        case target(Int)
    }

    case row(LUIVirtualRowIndices.Slot, ID)
    case band(LUIVirtualListBand)
    case target(LUIVirtualRowIndices.Slot, LUIVirtualListBand)

    var id: ID {
        switch self {
        case let .row(_, id): id
        case let .band(band): .band(band.source, band.indices)
        case let .target(slot, _): .target(slot.id)
        }
    }
}

private struct LUIVirtualListBand {
    let source: Int
    let indices: Range<Int>
    let extents: LUISparseRowExtents

    var height: CGFloat {
        max(0, extents.origin(indices.upperBound) - extents.origin(indices.lowerBound) - extents.gap)
    }

    func visibleIndices(frame: CGRect, viewportHeight: CGFloat) -> ClosedRange<Int>? {
        guard frame.maxY > -16, frame.minY < viewportHeight + 16 else { return nil }
        let origin = extents.origin(indices.lowerBound)
        func index(at y: CGFloat) -> Int {
            let position = origin + min(max(0, y - frame.minY), height)
            return min(max(indices.lowerBound, extents.index(at: position)), indices.upperBound - 1)
        }
        return index(at: -16)...index(at: viewportHeight + 16)
    }
}

private struct LUIVirtualListBandView: View {
    let band: LUIVirtualListBand
    let backend: LUIAppleBackend
    let tracker: LUIVirtualWindowTracker
    let coordinateSpace: LUIScrollTitleCoordinateSpace
    let viewportHeight: CGFloat

    var body: some View {
        Color.clear.frame(height: band.height)
            .accessibilityHidden(true)
            .onGeometryChange(for: ClosedRange<Int>?.self) {
                band.visibleIndices(frame: $0.frame(in: .named(coordinateSpace)), viewportHeight: viewportHeight)
            } action: { range in
                tracker.updateBand(window: band.source, span: band.indices, visible: range, backend: backend)
            }
            .onDisappear {
                tracker.updateBand(window: band.source, span: band.indices, visible: nil, backend: backend)
            }
    }
}
#endif

// Window sources expose their total size independently of their mounted
// children. Stable slot identities let LazyVStack retain measured heights
// while distant OCaml scopes and native node models are evicted.
fileprivate struct LUIVirtualWindow {
    let count: Int
    let start: Int
    let length: Int
    let extent: CGFloat
    let firstSectionCount: Int
    let firstSectionInset: CGFloat
    let pinnedIndex: Int?
    let sectionTitles: [(index: Int, title: String)]

    func sectionTitle(at index: Int) -> String? {
        var lower = 0
        var upper = sectionTitles.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if sectionTitles[middle].index <= index { lower = middle + 1 }
            else { upper = middle }
        }
        return lower > 0 ? sectionTitles[lower - 1].title : nil
    }

    init?(_ encoded: String?, itemExtent: Double? = nil) {
        guard let encoded else { return nil }
        var attributes: [String: String] = [:]
        for record in encoded.split(separator: "\u{1e}") {
            let pair = record.split(separator: "\u{1f}", maxSplits: 1)
            if pair.count == 2 { attributes[String(pair[0])] = String(pair[1]) }
        }
        guard let count = attributes["data-virtual-count"].flatMap(Int.init), count >= 0,
              let start = attributes["data-virtual-start"].flatMap(Int.init), start >= 0 else { return nil }
        sectionTitles = attributes.compactMap { key, title -> (index: Int, title: String)? in
            let prefix = "data-section-title-"
            guard key.hasPrefix(prefix), let index = Int(key.dropFirst(prefix.count)),
                  index >= 0 else { return nil }
            return (index: index, title: title)
        }.sorted { $0.index < $1.index }
        self.count = count
        self.start = start
        length = min(max(0, count - start), max(0,
            attributes["data-virtual-length"].flatMap(Int.init) ?? (count - start)))
        let pinned = attributes["data-pinned-index"].flatMap(Int.init) ?? -1
        pinnedIndex = (0..<count).contains(pinned) ? pinned : nil
        firstSectionCount = min(count, max(0, attributes["data-first-section-count"].flatMap(Int.init) ?? 0))
        firstSectionInset = max(0, attributes["data-first-section-inset"].flatMap(Double.init) ?? 0)
        let legacy = attributes["data-item-extent"].flatMap(Double.init)
        extent = itemExtent ?? (legacy.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 32)
    }
}

// A measurement is consumed when a slot becomes a placeholder. Recording it
// must not invalidate the same row immediately after its first layout.
private final class LUIVirtualRowMeasurement {
    var size: CGSize?
    var frame: CGRect?
}

private struct LUIVirtualListRow: View {
    let row: LUIVirtualListView.SectionRow
    let backend: LUIAppleBackend
    let tracker: LUIVirtualWindowTracker
    let coordinateSpace: LUIScrollTitleCoordinateSpace
    let viewportHeight: CGFloat
    let contentWidth: CGFloat?
    let onMeasure: (LUIVirtualListView.SlotID, CGSize, Bool) -> Void
    @State private var measurement = LUIVirtualRowMeasurement()

    private struct SlotSize: Equatable {
        let id: LUIVirtualListView.SlotID
        let size: CGSize
    }

    var body: some View {
        Group {
            if let nodeID = row.nodeID {
                LUIAnyNodeView(nodeID: nodeID, backend: backend)
                    .equatable()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: SlotSize.self) {
                        SlotSize(id: row.id, size: CGSize(width: contentWidth ?? $0.size.width, height: $0.size.height))
                    } action: { value in
                        if value.size.height > 0 {
                            measurement.size = value.size
                            onMeasure(value.id, value.size, row.tracksSectionHeight)
                        }
                    }
            } else {
                let height = measurement.size.flatMap { size in
                    LUIVirtualRowFrames.matchesWidth(size.width, contentWidth) ? size.height : nil
                }
                Color.clear.frame(height: height ?? row.estimatedHeight)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: row.tracksSectionHeight) { _, tracks in
            if tracks, let size = measurement.size { onMeasure(row.id, size, true) }
        }
        .onGeometryChange(for: CGRect.self) { geometry in
            geometry.frame(in: .named(coordinateSpace))
        } action: { frame in
            measurement.frame = frame
            updateVisibility()
        }
        .onChange(of: row.id) { _, _ in updateVisibility() }
        .onChange(of: viewportHeight) { _, _ in updateVisibility() }
        .onAppear {
            if row.tracksSectionHeight, let size = measurement.size { onMeasure(row.id, size, true) }
            // Lazy stacks can reuse a previously visible slot without another
            // geometry change. Restore its registration after onDisappear.
            updateVisibility()
        }
        .onDisappear {
            tracker.update(row: ObjectIdentifier(measurement), slot: nil, backend: backend)
        }
    }

    private func updateVisibility() {
        guard row.id.offset >= 0, let frame = measurement.frame else { return }
        let visible = frame.maxY > -16 && frame.minY < viewportHeight + 16
        tracker.update(row: ObjectIdentifier(measurement), slot: visible ? row.id : nil, backend: backend)
    }
}

@MainActor
private final class LUIVirtualWindowTracker {
    private var visible: [ObjectIdentifier: LUIVirtualListView.SlotID] = [:]
    private var visibleBands: [Int: [Range<Int>: ClosedRange<Int>]] = [:]
    private var emitted: [Int: ClosedRange<Int>] = [:]
    private var pending: Task<Void, Never>?

    func update(row: ObjectIdentifier, slot: LUIVirtualListView.SlotID?, backend: LUIAppleBackend) {
        guard visible[row] != slot else { return }
        visible[row] = slot
        schedule(backend)
    }

    func updateBand(window: Int, span: Range<Int>, visible: ClosedRange<Int>?, backend: LUIAppleBackend) {
        visibleBands[window, default: [:]][span] = visible
        schedule(backend)
    }

    private func schedule(_ backend: LUIAppleBackend) {
        guard pending == nil else { return }
        pending = Task { @MainActor [weak self, weak backend] in
            await Task.yield()
            guard let self, let backend else { return }
            self.pending = nil
            let slotsByWindow = Dictionary(grouping: self.visible.values, by: \.source)
            for window in Set(slotsByWindow.keys).union(self.visibleBands.keys) {
                let offsets = slotsByWindow[window]?.map(\.offset)
                var first = offsets?.min()
                var last = offsets?.max()
                if let bands = self.visibleBands[window] {
                    for band in bands.values {
                        first = min(first ?? band.lowerBound, band.lowerBound)
                        last = max(last ?? band.upperBound, band.upperBound)
                    }
                }
                guard let first, let last else { continue }
                let range = first...last
                if self.emitted[window] != range {
                    self.emitted[window] = range
                    backend.performVisibleRange(node: window, first: first, last: last)
                }
            }
        }
    }
}

// Each scroll axis needs its own stack: VStack for vertical, HStack for
// horizontal (`~orientation:`horizontal`).
// Each scroll axis needs its own stack: VStack for vertical, HStack for
// horizontal (`~orientation:`horizontal`).
struct LUIVerticalScrollContent: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        VStack(
            alignment: .leading,
            spacing: CGFloat(model.property(.gap)?.intValue ?? 0)
        ) {
            ForEach(model.children, id: \.self) { childID in
                LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
            }
        }
    }
}

private struct LUIGridView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    var body: some View {
        if LUIContainerLayout.active(model) {
            LUIResponsiveContainer(model: model, backend: backend, children: model.flowChildren.filter { model.childData.layout[$0]?.derived.absoluteInsets == nil })
        } else {
            LazyVGrid(columns: gridItems, spacing: gap) {
                ForEach(model.children.filter {
                    model.childData.layout[$0]?.kind != .contextMenu
                }, id: \.self) { childID in
                    LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
                }
            }
        }
    }

    private var gap: CGFloat { CGFloat(model.property(.gap)?.intValue ?? 0) }
    private var columnCount: Int {
        let requested = model.property(.columns)?.intValue ?? 0
        return max(1, requested > 0 ? requested : model.children.count)
    }
    private var gridItems: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: gap),
            count: columnCount
        )
    }
}

private struct LUISeparatorView: View {
    let model: LUINodeModel

    @ViewBuilder
    var body: some View {
        // Rectangle honors the declared orientation regardless of the parent
        // stack axis — Divider adapts to its container instead.
        if model.property(.orientation)?.stringValue == "vertical" {
            separatorColor
                .frame(width: 1)
                .frame(maxHeight: .infinity)
        } else {
            separatorColor
                .frame(height: 1)
                .frame(maxWidth: .infinity)
        }
    }

    private var separatorColor: Color {
        #if os(macOS)
        Color(nsColor: .separatorColor)
        #else
        Color(uiColor: .separator)
        #endif
    }
}

/// `listRowBackground` has no "keep the default" branch, so the themed row
/// color is applied through a conditional modifier instead of `nil`.
private struct LUINavigationFormRowSurfaceModifier: ViewModifier {
    let semanticColors: [String: Color]

    @ViewBuilder
    func body(content: Content) -> some View {
        if let rowBackground = semanticColors["card"] ?? semanticColors["background"] {
            content.listRowBackground(rowBackground)
        } else {
            content
        }
    }
}

struct LUITextDraftState: Equatable {
    private(set) var text: String
    /// Increments when an authoritative wire value replaces the visible draft.
    private(set) var authoritativeRevision = 0
    private var userEdited = false

    init(source: String) {
        text = source
    }

    mutating func edit(_ next: String) {
        if next != text { userEdited = true }
        text = next
    }

    mutating func reconcile(source: String, focused: Bool) {
        if text == source {
            userEdited = false
            return
        }
        // Only a draft the user actually typed is protected while focused:
        // when another field generation owned the real first responder, this
        // copy's text stays model-driven instead of freezing on the
        // placeholder while the model already holds the typed value.
        if !focused || source.isEmpty || !userEdited {
            text = source
            userEdited = false
            authoritativeRevision += 1
        }
    }
}

enum LUITextControlVisualPolicy {
    static func usesComposerPlaceholder(kind: LUINodeKind, styleClass: String?) -> Bool {
        kind == .textarea && styleClass == "composer-input"
    }

    static func caretColor(semanticColors: [String: Color]) -> Color {
        semanticColors["ring"] ?? semanticColors["primary"] ?? .accentColor
    }

    static func composerPlaceholderColor(semanticColors: [String: Color]) -> Color {
        semanticColors["muted-foreground"] ?? .secondary
    }
}

@available(iOS 18.0, macOS 15.0, *)
private struct LUISelectionTrackingTextField: View {
    private struct ControlKey: Hashable {
        let anchor: Int
        let head: Int
        let text: String
    }

    let placeholder: String
    let text: Binding<String>
    let axis: Axis
    let selectionAnchor: Int?
    let selectionHead: Int?
    let onSelection: (TextSelection) -> Void
    @State private var selection: TextSelection?
    @State private var appliedControlKey: ControlKey?

    private var controlKey: ControlKey {
        ControlKey(
            anchor: selectionAnchor ?? -1,
            head: selectionHead ?? -1,
            text: text.wrappedValue
        )
    }

    var body: some View {
        TextField(placeholder, text: text, selection: $selection, axis: axis)
            .task(id: controlKey) {
                await Task.yield()
                guard !Task.isCancelled else { return }
                applyControlledSelection()
            }
            .onChange(of: selection) { _, next in
                if let next { onSelection(next) }
            }
    }

    private func applyControlledSelection() {
        guard let selectionAnchor, let selectionHead else {
            appliedControlKey = nil
            return
        }
        guard appliedControlKey != controlKey else { return }
        guard let anchor = Self.index(atUTF8Offset: selectionAnchor, in: text.wrappedValue),
              let head = Self.index(atUTF8Offset: selectionHead, in: text.wrappedValue) else {
            return
        }
        if anchor == head {
            selection = TextSelection(insertionPoint: anchor)
        } else {
            let lower = min(anchor, head)
            let upper = max(anchor, head)
            selection = TextSelection(range: lower..<upper)
        }
        appliedControlKey = controlKey
    }

    private static func index(atUTF8Offset offset: Int, in text: String) -> String.Index? {
        guard offset >= 0, offset <= text.utf8.count else { return nil }
        var consumed = 0
        var index = text.startIndex
        while consumed < offset, index < text.endIndex {
            let next = text.index(after: index)
            consumed += text[index..<next].utf8.count
            guard consumed <= offset else { return nil }
            index = next
        }
        return consumed == offset ? index : nil
    }
}

private struct LUITextControlView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    let grouped: Bool
    @Environment(\.luiIsNativeFormRow) private var isNativeFormRow
    @Environment(\.luiSemanticColors) private var semanticColors
    @State private var draftState: LUITextDraftState
    @State private var focusMount = UUID()
    @FocusState private var focused: Bool

    init(model: LUINodeModel, backend: LUIAppleBackend, grouped: Bool = false) {
        self.model = model
        self.backend = backend
        self.grouped = grouped
        _draftState = State(initialValue: LUITextDraftState(source: model.text))
    }

    var body: some View {
        // Keep the wire text in the view's observation dependency set; the
        // visual binding itself is draft-backed, so without this read SwiftUI
        // can leave a focused control unaware of authoritative model updates.
        let wireText = model.text
        let draftBaseline = draftState.text
        let composerInput = LUITextControlVisualPolicy.usesComposerPlaceholder(
            kind: model.kind,
            styleClass: model.derived.styleClass
        )
        Group {
            if grouped || isNativeFormRow {
                field.textFieldStyle(.plain)
            } else if composerInput {
                field.textFieldStyle(.plain)
            } else if model.kind == .searchField || model.kind == .textarea {
                field
            } else {
                #if os(iOS)
                field.luiInputSurface(isFocused: focused)
                #else
                field.textFieldStyle(.roundedBorder)
                #endif
            }
        }
            .modifier(LUIReadOnlyTextControl(readOnly: model.property(.readOnly)?.boolValue == true))
            .disabled(!model.isEnabled)
            .tint(LUITextControlVisualPolicy.caretColor(semanticColors: semanticColors))
            .focused($focused)
            .onSubmit { try? backend.performSubmit(node: model.id) }
            .onAppear {
                // A replacement can mount in the same batch that cleared or
                // replaced the model text. Reconcile once after mount as well
                // as on later changes so that batch cannot leave the native
                // draft permanently behind the wire value.
                if model.property(.text) != nil {
                    draftState.reconcile(source: model.text, focused: false)
                }
                if model.requestsAutofocus { focused = true }
            }
            .task(id: backend.focusRequestToken(for: model) ?? focusMount) {
                // A replacement can mount synchronously during apply, just
                // before the host queues its focus request for the new node.
                await Task.yield()
                guard !Task.isCancelled, let token = backend.focusRequestToken(for: model),
                      backend.consumeFocusRequest(token, for: model) else { return }
                focused = true
            }
            .onDisappear {
                backend.controlFocusChanged(model: model, mount: focusMount, focused: false)
            }
            // autofocus is an edge-triggered focus request: any transition
            // is a request, so repeated requests refocus even when the flag
            // was already true while the field was unfocused.
            .onChange(of: model.requestsAutofocus) { _, _ in
                focused = true
            }
            .onChange(of: wireText) { _, next in
                draftState.reconcile(source: next, focused: focused)
            }
            .task(id: wireText.isEmpty) {
                // `onChange` can be swallowed when the same batch remounts a
                // control and updates its wire value. Reconcile once more after
                // the batch so authoritative clears cannot leave a stale draft.
                // If the user typed again before this fallback ran, their newer
                // draft wins over the pre-edit baseline captured by this task.
                await Task.yield()
                guard !Task.isCancelled, draftState.text == draftBaseline,
                      model.property(.text) != nil else { return }
                draftState.reconcile(source: wireText, focused: focused)
            }
            .onChange(of: focused) { _, next in
                backend.controlFocusChanged(model: model, mount: focusMount, focused: next)
                // Same unbound-field guard as the non-grouped field: don't
                // reset a draft to a wire `text` the app never emitted.
                if !next, model.property(.text) != nil {
                    draftState.reconcile(source: model.text, focused: false)
                }
            }
    }

    @ViewBuilder
    private var field: some View {
        if model.kind == .secureField {
            SecureField(
                model.property(.placeholder)?.stringValue ?? "",
                text: binding
            )
        } else if model.kind == .textarea {
            let composer = LUITextControlVisualPolicy.usesComposerPlaceholder(kind: model.kind, styleClass: model.derived.styleClass)
            let placeholder = composer ? "" : model.property(.placeholder)?.stringValue ?? ""
            let controlsSelection = model.property(.selectionAnchor)?.intValue != nil
                && model.property(.selectionHead)?.intValue != nil
            if #available(iOS 18.0, macOS 15.0, *), model.supportsSelection || controlsSelection {
                LUISelectionTrackingTextField(
                    placeholder: placeholder,
                    text: binding,
                    axis: .vertical,
                    selectionAnchor: model.property(.selectionAnchor)?.intValue,
                    selectionHead: model.property(.selectionHead)?.intValue
                ) { selection in
                    if let offsets = Self.selectionByteOffsets(selection, in: draftState.text) {
                        try? backend.performSelectionChange(
                            node: model.id,
                            anchor: offsets.anchor,
                            head: offsets.head
                        )
                    }
                }
                .lineLimit(1...(composer ? 6 : Int.max))
                .submitLabel(model.property(.submitOnEnter)?.boolValue == true ? .send : .return)
                .overlay(alignment: .topLeading) {
                    if composer && draftState.text.isEmpty {
                        Text(model.property(.placeholder)?.stringValue ?? "")
                            .foregroundStyle(LUITextControlVisualPolicy.composerPlaceholderColor(semanticColors: semanticColors))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            } else {
                TextField(
                    placeholder,
                    text: binding,
                    axis: .vertical
                )
                .lineLimit(1...(composer ? 6 : Int.max))
                .submitLabel(model.property(.submitOnEnter)?.boolValue == true ? .send : .return)
                .overlay(alignment: .topLeading) {
                    if composer && draftState.text.isEmpty {
                        Text(model.property(.placeholder)?.stringValue ?? "")
                            .foregroundStyle(LUITextControlVisualPolicy.composerPlaceholderColor(semanticColors: semanticColors))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
        } else if model.kind == .searchField {
            #if os(iOS)
            iosSearchFieldRow
                .luiInputSurface(isFocused: focused)
            #else
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(
                    model.property(.placeholder)?.stringValue ?? "",
                    text: binding
                )
                .autocorrectionDisabled()
                .submitLabel(.search)
                if !draftState.text.isEmpty && model.property(.readOnly)?.boolValue != true {
                    Button {
                        draftState.edit("")
                        try? backend.performTextChange(node: model.id, text: "")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            #endif
        } else {
            #if os(macOS)
            if grouped || isNativeFormRow {
                LUIPlainTextField(
                    placeholder: model.property(.placeholder)?.stringValue ?? "",
                    text: binding,
                    authoritativeRevision: draftState.authoritativeRevision,
                    isEnabled: model.isEnabled,
                    isReadOnly: model.property(.readOnly)?.boolValue == true,
                    onSubmit: { try? backend.performSubmit(node: model.id) }
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(model.property(.placeholder)?.stringValue ?? "", text: binding)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            #else
            TextField(model.property(.placeholder)?.stringValue ?? "", text: binding)
                .frame(maxWidth: .infinity, alignment: .leading)
            #endif
        }
    }

    #if os(iOS)
    private var iosSearchFieldRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(
                model.property(.placeholder)?.stringValue ?? "",
                text: binding
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            if !draftState.text.isEmpty && model.property(.readOnly)?.boolValue != true {
                Button {
                    draftState.edit("")
                    try? backend.performTextChange(node: model.id, text: "")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }
    #endif

    @available(iOS 18.0, macOS 15.0, *)
    private static func selectionByteOffsets(
        _ selection: TextSelection,
        in text: String
    ) -> (anchor: Int, head: Int)? {
        let range: Range<String.Index>
        switch selection.indices {
        case .selection(let selected):
            range = selected
        case .multiSelection(let ranges):
            guard let first = ranges.ranges.first,
                  let last = ranges.ranges.last else { return nil }
            range = first.lowerBound..<last.upperBound
        @unknown default:
            return nil
        }
        return (
            text[..<range.lowerBound].utf8.count,
            text[..<range.upperBound].utf8.count
        )
    }

    private var binding: Binding<String> {
        Binding(
            get: { draftState.text },
            set: { next in
                guard model.property(.readOnly)?.boolValue != true else { return }
                draftState.edit(next)
                try? backend.performTextChange(node: model.id, text: next)
            }
        )
    }
}

enum LUISearchFieldPlacementPolicy {
    /// A direct `search-field` child renders through the container's native
    /// search affordance instead of an inline control.
    @MainActor
    static func searchableChildID(
        of parent: LUINodeModel,
        backend: LUIAppleBackend
    ) -> Int? {
        #if os(iOS)
        parent.children.first { backend.model(id: $0)?.kind == .searchField }
        #else
        nil
        #endif
    }
}

#if os(iOS)
/// Bridges a `search-field` node into `.searchable` on its container so the
/// system search bar (navigation bar or list header) replaces the inline field.
private struct LUISearchableNodeModifier: ViewModifier {
    let model: LUINodeModel?
    let backend: LUIAppleBackend
    @State private var draft: LUITextDraftState
    @State private var representedModel: LUINodeModel?
    @State private var presented = false
    @State private var focusMount = UUID()
    @FocusState private var searchFocused: Bool

    init(model: LUINodeModel?, backend: LUIAppleBackend) {
        self.model = model
        self.backend = backend
        _draft = State(initialValue: LUITextDraftState(source: model?.text ?? ""))
        _representedModel = State(initialValue: model)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if let model, model.isEnabled {
            let searchable = content
                .searchable(
                    text: Binding(
                        get: { draft.text },
                        set: { next in
                            guard model.property(.readOnly)?.boolValue != true else { return }
                            draft.edit(next)
                            try? backend.performTextChange(node: model.id, text: next)
                        }
                    ),
                    isPresented: $presented,
                    prompt: Text(verbatim: model.property(.placeholder)?.stringValue ?? "")
                )
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .modifier(LUIReadOnlyTextControl(readOnly: model.property(.readOnly)?.boolValue == true,
                                               nativeSearch: true))
                .onSubmit(of: .search) {
                    try? backend.performSubmit(node: model.id)
                }
                .task(id: backend.focusRequestToken(for: model) ?? focusMount) {
                    await Task.yield()
                    guard !Task.isCancelled, let token = backend.focusRequestToken(for: model),
                          backend.consumeFocusRequest(token, for: model) else { return }
                    presentSearch()
                }
                .onAppear {
                    reconcileModelIdentity()
                    if model.requestsAutofocus { presentSearch() }
                }
                .onChange(of: model.requestsAutofocus) { _, _ in presentSearch() }
                .onDisappear {
                    backend.controlFocusChanged(model: model, mount: focusMount, focused: false)
                }
                .onChange(of: presented) { _, next in
                    if !next {
                        backend.controlFocusChanged(model: model, mount: focusMount, focused: false)
                        if model.property(.text) != nil {
                            draft.reconcile(source: model.text, focused: false)
                        }
                    }
                }
                .onChange(of: model.text) { _, next in
                    draft.reconcile(source: next, focused: presented)
                }
                .onChange(of: ObjectIdentifier(model)) { _, _ in
                    reconcileModelIdentity()
                    if model.requestsAutofocus { presentSearch() }
                }
            if #available(iOS 18.0, *) {
                searchable
                    .searchFocused($searchFocused)
                    .onChange(of: searchFocused) { _, next in
                        backend.controlFocusChanged(model: model, mount: focusMount, focused: next)
                    }
            } else {
                searchable
            }
        } else {
            content
        }
    }

    private func reconcileModelIdentity() {
        guard representedModel !== model else { return }
        representedModel = model
        draft = LUITextDraftState(source: model?.text ?? "")
        focusMount = UUID()
        presented = false
        searchFocused = false
    }

    private func presentSearch() {
        guard let model, model.isEnabled, backend.model(id: model.id) === model else { return }
        presented = true
        if #available(iOS 18.0, *) { searchFocused = true }
    }
}
#endif

private struct LUIRadioGroupView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    @ViewBuilder
    var body: some View {
        #if os(macOS)
        if LUIRadioGroupVisualPolicy.usesMenuStyle(
            model.derived.styleClass
        ) {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.radioGroup)
        }
        #else
        if LUIRadioGroupVisualPolicy.usesSegmentedStyle(
            model.derived.styleClass
        ) {
            picker.pickerStyle(.segmented)
        } else {
            picker.pickerStyle(.menu)
        }
        #endif
    }

    private var picker: some View {
        Picker(groupLabel, selection: selection) {
            ForEach(choices) { choice in
                Text(verbatim: choice.text)
                    .tag(Optional(choice.id))
            }
        }
        .disabled(!choices.contains(where: \.isEnabled))
    }

    private var choices: [LUINodeModel] {
        model.children.compactMap { childID in
            guard model.childData.layout[childID]?.kind == .radio else {
                return nil
            }
            return backend.model(id: childID)
        }
    }

    private var selection: Binding<Int?> {
        Binding(
            get: { choices.first(where: \.isChecked)?.id },
            set: { selectedID in
                guard let selectedID,
                      let choice = backend.model(id: selectedID),
                      choice.isEnabled else { return }
                try? backend.performChange(node: selectedID)
            }
        )
    }

    private var groupLabel: String {
        model.property(.accessibilityLabel)?.stringValue ?? "Options"
    }
}

private struct LUICheckboxView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.luiSemanticColors) private var semanticColors

    private var indicatorColor: Color {
        LUIThemeColorResolver.color(model.property(.foreground)?.stringValue, semanticColors: semanticColors, foreground: true)
            ?? (model.isChecked ? .accentColor : .secondary)
    }

    var body: some View {
        #if os(macOS)
        Toggle(
            isOn: Binding(
                get: { model.isChecked },
                set: { try? backend.performToggle(node: model.id, checked: $0) }
            )
        ) {
            Text(model.text)
                .opacity(model.property(.labelOpacity)?.doubleValue ?? 1)
        }
        .toggleStyle(.checkbox)
        .tint(indicatorColor)
        .disabled(!model.isEnabled)
        #else
        Button {
            try? backend.performToggle(
                node: model.id,
                checked: !model.isChecked
            )
        } label: {
            Label {
                Text(model.text)
                    .opacity(model.property(.labelOpacity)?.doubleValue ?? 1)
            } icon: {
                Image(systemName: checkboxImageName)
                    .foregroundStyle(indicatorColor)
            }
        }
        .buttonStyle(.plain)
        .disabled(!model.isEnabled)
        .frame(minHeight: 44)
        .accessibilityAddTraits(model.isChecked ? .isSelected : [])
        #endif
    }

    private var checkboxImageName: String {
        #if os(iOS)
        return model.isChecked ? "checkmark.circle.fill" : "circle"
        #else
        return model.isChecked ? "checkmark.square.fill" : "square"
        #endif
    }
}

enum LUIIntrinsicSurfacePolicy {
    static func fillsWidth(kind: LUINodeKind, grow: Double) -> Bool {
        kind == .box && grow > 0
    }
}

enum LUISurfaceFramePolicy {
    static func usesIntrinsicHeight(kind: LUINodeKind, styleClass: String?) -> Bool {
        let classes = styleClass?.split(separator: " ") ?? []
        return (kind == .textarea && classes.contains("composer-input")) ||
            (kind == .column && classes.contains("composer-surface"))
    }
    // The minimum-height surface must preserve a stretch row's ideal height
    // under parent compression. Positioned and explicitly sized rows stay flexible.
    @MainActor
    static func rowIsIntrinsicHeight(model: LUINodeModel) -> Bool {
        model.kind == .row
            && (model.property(.cross)?.stringValue ?? "stretch") == "stretch"
            && model.derived.grow <= 0
            && model.surfaceHeight == nil
            && model.derived.absoluteInsets == nil
    }

    // A minimum is not a cap: a non-growing column must keep its content's
    // ideal height rather than center taller children in a compressed frame.
    @MainActor
    static func columnIsIntrinsicHeight(model: LUINodeModel) -> Bool {
        model.kind == .column
            && model.surfaceMinHeight != nil
            && model.derived.grow <= 0
            && model.surfaceHeight == nil
            && model.surfaceMaxHeight == nil
            && model.derived.absoluteInsets == nil
    }

    static func usesTopLeadingAlignment(kind: LUINodeKind) -> Bool {
        kind == .textarea
    }
}

enum LUISurfaceEmphasisPolicy {
    static func opacity(
        kind: LUINodeKind,
        isEnabled: Bool,
        hasExplicitBackground: Bool
    ) -> Double {
        kind == .button && !isEnabled && hasExplicitBackground ? 0.5 : 1.0
    }
}

enum LUIBorderRenderingPolicy {
    static func drawsBorder(width: CGFloat) -> Bool {
        width > 0
    }
}

enum LUIClipRenderingPolicy {
    static func clipsContent(
        kind: LUINodeKind,
        background: String?,
        cornerRadius: CGFloat,
        borderWidth: CGFloat
    ) -> Bool {
        let isSemanticSurface = switch kind {
        case .panel, .card, .resizable, .alert, .bubble, .tabs: true
        default: false
        }
        let hasVisibleBackground = background != nil && background != "transparent"
        return isSemanticSurface || hasVisibleBackground || cornerRadius > 0 || borderWidth > 0
    }

    /// Clip the content before applying its glass background, so the outer
    /// clip does not trim the material's outline and shadows. A glass
    /// container follows the same order for its descendant glass surfaces.
    static func clipsInsideGlass(background: String?, inFusedCapsule: Bool) -> Bool {
        let isGlassSurface = background == "glass-container" ||
            (background == "glass" && !inFusedCapsule)
        guard isGlassSurface else { return false }
        if #available(iOS 26.0, macOS 26.0, *) { return true }
        return false
    }
}

private struct LUIOptionalClipModifier: ViewModifier {
    let cornerRadius: CGFloat
    let clipsContent: Bool
    var usesCapsule = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if clipsContent {
            if usesCapsule {
                content.clipShape(Capsule())
            } else {
                content.clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            }
        } else {
            content
        }
    }
}

enum LUIGlassShapePolicy {
    /// Wire `corner_radius` values that already describe a full pill — the
    /// 999 sentinel used by capsule chrome, or any radius at least half the
    /// declared height — select `Capsule()` on glass surfaces so Liquid
    /// Glass gets capsule geometry instead of a clamped rounded rectangle.
    static func isPill(cornerRadius: CGFloat, height: CGFloat?) -> Bool {
        cornerRadius >= 999 || height.map { cornerRadius >= $0 / 2 } == true
    }
}

private struct LUIBackgroundStyleModifier: ViewModifier {
    let name: String?
    let color: Color
    let shape: AnyShape
    let isPill: Bool
    let clipsContent: Bool
    let clipRadius: CGFloat
    @Environment(\.luiInFusedCapsule) private var inFusedCapsule

    /// Inside a fused capsule — a hoisted `ControlGroup` (system-drawn glass)
    /// or a `button_group` node carrying its own `glass` background — the
    /// enclosing capsule is already the chrome, so a child's own glass would
    /// stack into a dense inner circle.
    private var suppressesOwnGlass: Bool { inFusedCapsule }

    @ViewBuilder
    func body(content: Content) -> some View {
        let glassShape: AnyShape = isPill ? AnyShape(Capsule()) : shape
        if name == "bar" {
            // System chrome material (`.background(.bar)`), for edge-pinned
            // bars that should pick up the platform bar treatment.
            content.background(.bar, in: shape)
        } else if name == "glass", !suppressesOwnGlass {
            if #available(iOS 26.0, macOS 26.0, *) {
                content
                    .modifier(LUIOptionalClipModifier(
                        cornerRadius: clipRadius,
                        clipsContent: clipsContent,
                        usesCapsule: isPill
                    ))
                    // A background decorates its descendants; it must not own
                    // a glass gesture over their presented native menus.
                    .glassEffect(.regular, in: glassShape)
            } else {
                content.background(.regularMaterial, in: glassShape)
            }
        } else if name == "glass-container" {
            // `content` is the node's whole subtree, so wrapping it groups
            // descendant glass surfaces into one fused Liquid Glass region.
            if #available(iOS 26.0, macOS 26.0, *) {
                GlassEffectContainer {
                    content
                        .modifier(LUIOptionalClipModifier(
                            cornerRadius: clipRadius,
                            clipsContent: clipsContent,
                            usesCapsule: isPill
                        ))
                        .background(color, in: shape)
                }
            } else {
                content.background(color, in: shape)
            }
        } else {
            content.background(color, in: shape)
        }
    }
}

enum LUIPlainContainerSurfacePolicy {
    private static let decoratedProperties: Set<LUIProperty> = [
        .background, .foreground, .borderColor, .borderWidth, .cornerRadius,
        .opacity, .tooltip,
        .margin, .marginHorizontal, .marginVertical, .marginTop, .marginRight,
        .marginBottom, .marginLeft, .containerRelativeFrame, .containerRelativeFrameInset
    ]

    static func applies(kind: LUINodeKind, properties: [LUIProperty: LUIWireValue], styleClass: String?) -> Bool {
        guard kind == .row || kind == .column || kind == .box,
              !properties.keys.contains(where: { decoratedProperties.contains($0) }) else { return false }
        let classes = styleClass?.split(separator: " ") ?? []
        return !classes.contains("body-line") && !classes.contains("composer-surface")
    }
}

// Plain layout containers need padding and sizing, not transparent shapes,
// empty overlays, zero-radius shadows and several unconstrained frame layers.
private struct LUIPlainContainerSurfaceModifier: ViewModifier {
    let model: LUINodeModel
    @Environment(\.luiAllocatedItem) private var allocatedItem
    private var allocated: Bool { allocatedItem == model.id }
    @Environment(\.luiPositionedChildID) private var positionedChildID

    @ViewBuilder func body(content: Content) -> some View {
        let padding = model.property(.padding)?.intValue ?? 0
        let horizontal = model.property(.paddingHorizontal)?.intValue ?? padding
        let vertical = model.property(.paddingVertical)?.intValue ?? padding
        let insets = positionedChildID == model.id ? model.derived.absoluteInsets : nil
        let fillsWidth = model.fillsParentWidth || LUIIntrinsicSurfacePolicy.fillsWidth(kind: model.kind, grow: model.derived.grow)
            || insets?.stretchesWidth == true
        let fillsHeight = insets?.stretchesHeight == true
        let padded = content.padding(EdgeInsets(
            top: CGFloat(model.property(.paddingTop)?.intValue ?? vertical),
            leading: CGFloat(model.property(.paddingLeft)?.intValue ?? horizontal),
            bottom: CGFloat(model.property(.paddingBottom)?.intValue ?? vertical),
            trailing: CGFloat(model.property(.paddingRight)?.intValue ?? horizontal)))
        if model.surfaceMinWidth != nil || model.surfaceMaxWidth != nil || model.surfaceMinHeight != nil || model.surfaceMaxHeight != nil {
            constrained(padded, fillsWidth: fillsWidth, fillsHeight: fillsHeight)
                .frame(minWidth: model.surfaceMinWidth.map(CGFloat.init),
                       maxWidth: model.surfaceMaxWidth.map(CGFloat.init),
                       minHeight: model.surfaceMinHeight.map(CGFloat.init),
                       maxHeight: model.surfaceMaxHeight.map(CGFloat.init))
                .fixedSize(horizontal: false,
                    vertical: LUISurfaceFramePolicy.rowIsIntrinsicHeight(model: model)
                        || LUISurfaceFramePolicy.columnIsIntrinsicHeight(model: model))
        } else {
            constrained(padded, fillsWidth: fillsWidth, fillsHeight: fillsHeight)
        }
    }

    @ViewBuilder private func constrained<C: View>(_ padded: C, fillsWidth: Bool, fillsHeight: Bool) -> some View {
        if allocated {
            padded.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if model.surfaceWidth != nil || model.surfaceHeight != nil {
            padded.frame(maxWidth: fillsWidth ? .infinity : nil, maxHeight: fillsHeight ? .infinity : nil,
                         alignment: .leading)
                .frame(width: model.surfaceWidth.map(CGFloat.init), height: model.surfaceHeight.map(CGFloat.init))
        } else if fillsWidth || fillsHeight {
            padded.frame(maxWidth: fillsWidth ? .infinity : nil, maxHeight: fillsHeight ? .infinity : nil,
                         alignment: .leading)
        } else { padded }
    }
}

private struct LUIHoverEventsModifier: ViewModifier {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    var isActive = true

    @ViewBuilder func body(content: Content) -> some View {
        #if os(macOS)
        if isActive && model.supportsPointer {
            content.background {
                LUIHoverTracking { inside in
                    if inside {
                        try? backend.performPointerEnter(node: model.id)
                    } else {
                        try? backend.performPointerLeave(node: model.id)
                    }
                }
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct LUIHoverOpacityModifier: ViewModifier {
    let model: LUINodeModel
    @Environment(\.isEnabled) private var isEnabled
    @State private var hoveredModel: LUINodeModel?

    func body(content: Content) -> some View {
        let identity = ObjectIdentifier(model)
        let baseOpacity = model.property(.opacity)?.doubleValue ?? 1
        let hoverOpacity = model.property(.hoverOpacity)?.doubleValue
        let opacity = hoveredModel === model && isEnabled && model.isEnabled
            ? hoverOpacity ?? baseOpacity : baseOpacity
        content
            .opacity(opacity)
            .onChange(of: identity) { hoveredModel = nil }
            .background {
                if hoverOpacity != nil {
                    #if os(macOS)
                    LUIHoverTracking { inside in
                        hoveredModel = inside ? model : nil
                    }
                    .onDisappear { if hoveredModel === model { hoveredModel = nil } }
                    #else
                    Color.clear.contentShape(Rectangle())
                    #endif
                }
            }
            #if !os(macOS)
            .onHover { inside in hoveredModel = inside ? model : nil }
            #endif
            .onDisappear {
                if hoveredModel === model { hoveredModel = nil }
            }
    }
}

private struct LUISurfaceModifier: ViewModifier {
    let model: LUINodeModel
    @Environment(\.luiAllocatedItem) private var allocatedItem
    private var allocated: Bool { allocatedItem == model.id }
    let backend: LUIAppleBackend
    @Environment(\.luiSemanticColors) private var semanticColors
    @Environment(\.luiInHoistedToolbar) private var inHoistedToolbar
    @Environment(\.luiInFusedCapsule) private var inFusedCapsule
    @Environment(\.luiPositionedChildID) private var positionedChildID

    /// The inner label of a hoisted icon-only button is floored to the 44pt
    /// bar-item target (see `LUIButtonView.hitTargetFloor`); this keeps the
    /// node's outer surface frame in step so it can't clip the hit region.
    private func floored(_ extent: Int?) -> Int? {
        guard inHoistedToolbar,
              model.kind == .button || model.kind == .toggleButton,
              !model.buttonIconName.isEmpty, model.text.isEmpty
        else { return extent }
        #if os(iOS)
        return max(extent ?? 0, 44)
        #else
        return extent
        #endif
    }

    @ViewBuilder func body(content: Content) -> some View {
        if LUIPlainContainerSurfacePolicy.applies(kind: model.kind, properties: model.properties, styleClass: model.derived.styleClass) {
            content
                .modifier(LUIPlainContainerSurfaceModifier(model: model))
                .modifier(LUIHoverEventsModifier(model: model, backend: backend))
                .modifier(LUIHoverOpacityModifier(model: model))
                .modifier(LUIContainerPressModifier(model: model, backend: backend))
        } else {
            decorated(content: content)
        }
    }

    private func decorated(content: Content) -> some View {
        let absoluteInsets = positionedChildID == model.id ? model.derived.absoluteInsets : nil
        let isSurface = model.kind == .panel || model.kind == .card ||
            model.kind == .resizable || model.kind == .alert || model.kind == .bubble
        let isTabs = model.kind == .tabs &&
            !LUISegmentedTabsView.supports(model: model)
        let defaultPadding = switch model.kind {
        case .card: 16
        case .panel: 12
        case .alert: 16
        case .bubble: 12
        default: isTabs ? 2 : 0
        }
        let padding = model.property(.padding)?.intValue ?? defaultPadding
        let horizontal = model.kind == .button
            ? 0
            : model.property(.paddingHorizontal)?.intValue ?? padding
        let vertical = model.property(.paddingVertical)?.intValue ?? padding
        let consumesOwnPadding = model.kind == .scroll ||
            (model.kind == .list && model.usesEndPinnedScrollSurface)
        let insets = consumesOwnPadding ? EdgeInsets() : EdgeInsets(
            top: CGFloat(model.property(.paddingTop)?.intValue ?? vertical),
            leading: CGFloat(model.property(.paddingLeft)?.intValue ?? horizontal),
            bottom: CGFloat(model.property(.paddingBottom)?.intValue ?? vertical),
            trailing: CGFloat(model.property(.paddingRight)?.intValue ?? horizontal)
        )
        let radius = CGFloat(
            model.property(.cornerRadius)?.intValue ?? (isSurface ? 12 : (isTabs ? 8 : 0))
        )
        let borderWidth = CGFloat(model.property(.borderWidth)?.intValue ?? (isSurface ? 1 : 0))
        let isPill = LUIGlassShapePolicy.isPill(
            cornerRadius: radius,
            height: model.surfaceHeight.map(CGFloat.init)
        )
        let shape: AnyShape = model.kind == .avatar
            ? AnyShape(Circle())
            : isPill ? AnyShape(Capsule()) : AnyShape(RoundedRectangle(cornerRadius: radius))
        let backgroundName = model.property(.background)?.stringValue
        let background = color(backgroundName) ??
            defaultBackground(isSurface: isSurface, isTabs: isTabs)
        let border = color(model.property(.borderColor)?.stringValue) ??
            (isSurface ? Color.secondary.opacity(0.35) : .clear)
        let castsShadow = model.kind == .panel &&
            model.property(.background)?.stringValue != "transparent"
        let clipsContent = LUIClipRenderingPolicy.clipsContent(
            kind: model.kind,
            background: backgroundName,
            cornerRadius: radius,
            borderWidth: borderWidth
        )
        let clipsInsideGlass = LUIClipRenderingPolicy.clipsInsideGlass(
            background: backgroundName,
            inFusedCapsule: inFusedCapsule
        )

        return content
            .padding(insets)
            .modifier(LUITooltipModifier(
                text: model.property(.tooltip)?.stringValue))
            .frame(
                maxWidth: allocated || model.fillsParentWidth || LUIIntrinsicSurfacePolicy.fillsWidth(
                    kind: model.kind,
                    grow: model.derived.grow
                ) || absoluteInsets?.stretchesWidth == true ? .infinity : nil,
                maxHeight: allocated || absoluteInsets?.stretchesHeight == true ? .infinity : nil,
                alignment: .leading
            )
            .frame(
                width: allocated ? nil : LUIExplicitFramePolicy.width(
                    kind: model.kind,
                    requested: floored(model.surfaceWidth)
                ).map(CGFloat.init),
                height: allocated ? nil : floored(model.surfaceHeight).map(CGFloat.init)
            )
            .modifier(LUIBodyLineControlModifier(
                enabled: model.derived.styleClassTokens.contains("body-line"),
                width: model.surfaceWidth.map(CGFloat.init),
                minimumHeight: CGFloat(model.surfaceHeight ?? 24)
            ))
            .frame(
                minWidth: model.kind == .resizable ? nil : model.surfaceMinWidth.map(CGFloat.init),
                maxWidth: model.kind == .resizable ? nil : model.surfaceMaxWidth.map(CGFloat.init),
                minHeight: model.surfaceMinHeight.map(CGFloat.init),
                maxHeight: model.surfaceMaxHeight.map(CGFloat.init),
                alignment: LUISurfaceFramePolicy.usesTopLeadingAlignment(kind: model.kind)
                    ? .topLeading
                    : .center
            )
            // A bounded composer grows with its text. Asking the flexible
            // frame for its ideal height prevents maxHeight from filling
            // the overlay's remaining space for a one-line draft.
            .fixedSize(
                horizontal: false,
                vertical: LUISurfaceFramePolicy.usesIntrinsicHeight(
                    kind: model.kind,
                    styleClass: model.derived.styleClass
                ) || LUISurfaceFramePolicy.rowIsIntrinsicHeight(model: model)
                    || LUISurfaceFramePolicy.columnIsIntrinsicHeight(model: model)
            )
            .modifier(
                LUIContainerRelativeFrameModifier(
                    axes: model.containerRelativeFrame,
                    inset: CGFloat(model.containerRelativeFrameInset)
                )
            )
            .modifier(
                LUIOptionalForegroundModifier(
                    usesSecondaryStyle: LUIThemeColorPolicy.usesSecondaryStyle(
                        model.property(.foreground)?.stringValue, semanticColors: semanticColors),
                    foreground: foregroundColor(model.property(.foreground)?.stringValue) ??
                        (LUIThemeColorPolicy.usesDefaultForeground(kind: model.kind)
                            ? defaultForeground
                            : nil)
                )
            )
            .modifier(LUIBackgroundStyleModifier(
                name: backgroundName,
                color: background,
                shape: shape,
                isPill: model.kind != .avatar && LUIGlassShapePolicy.isPill(
                    cornerRadius: radius,
                    height: allocated ? nil : floored(model.surfaceHeight).map(CGFloat.init)
                ),
                clipsContent: clipsContent && clipsInsideGlass,
                clipRadius: radius
            ))
            .shadow(
                color: castsShadow ? .black.opacity(0.12) : .clear,
                radius: castsShadow ? 4 : 0,
                y: castsShadow ? 2 : 0
            )
            .overlay {
                if LUIBorderRenderingPolicy.drawsBorder(width: borderWidth) {
                    shape.stroke(
                        border,
                        lineWidth: borderWidth
                    )
                }
            }
            .opacity(LUISurfaceEmphasisPolicy.opacity(
                kind: model.kind,
                isEnabled: model.isEnabled,
                hasExplicitBackground: backgroundName != nil
            ))
            .modifier(LUIHoverOpacityModifier(model: model))
            .modifier(LUIHoverEventsModifier(model: model, backend: backend))
            .modifier(LUIOptionalClipModifier(
                cornerRadius: radius,
                clipsContent: clipsContent && !clipsInsideGlass,
                usesCapsule: isPill
            ))
            .modifier(LUIContainerPressModifier(model: model, backend: backend))
            // Margin is space outside the visual box: outer padding applied
            // after background/border/shadow/clip. leading/trailing stand in
            // for left/right — identical in LTR and mirrored in RTL.
            .padding(.top, marginTop)
            .padding(.leading, marginLeading)
            .padding(.bottom, marginBottom)
            .padding(.trailing, marginTrailing)
    }

    /// CSS-style margin resolution: side ?? axis ?? shorthand ?? 0.
    private var marginTop: CGFloat {
        let base = model.property(.margin)?.intValue ?? 0
        let vertical = model.property(.marginVertical)?.intValue ?? base
        return CGFloat(model.property(.marginTop)?.intValue ?? vertical)
    }

    private var marginBottom: CGFloat {
        let base = model.property(.margin)?.intValue ?? 0
        let vertical = model.property(.marginVertical)?.intValue ?? base
        return CGFloat(model.property(.marginBottom)?.intValue ?? vertical)
    }

    private var marginLeading: CGFloat {
        let base = model.property(.margin)?.intValue ?? 0
        let horizontal = model.property(.marginHorizontal)?.intValue ?? base
        return CGFloat(model.property(.marginLeft)?.intValue ?? horizontal)
    }

    private var marginTrailing: CGFloat {
        let base = model.property(.margin)?.intValue ?? 0
        let horizontal = model.property(.marginHorizontal)?.intValue ?? base
        return CGFloat(model.property(.marginRight)?.intValue ?? horizontal)
    }

    private func foregroundColor(_ name: String?) -> Color? {
        LUIThemeColorResolver.color(name, semanticColors: semanticColors, foreground: true)
    }

    private func color(_ name: String?) -> Color? {
        LUIThemeColorResolver.color(name, semanticColors: semanticColors)
    }

    private func defaultBackground(isSurface: Bool, isTabs: Bool) -> Color {
        if model.kind == .bubble && model.property(.variant)?.stringValue == "primary" {
            return .accentColor
        }
        if model.kind == .bubble && model.property(.variant)?.stringValue == "ghost" {
            return .clear
        }
        if model.kind == .alert && model.property(.variant)?.stringValue == "destructive" {
            return .red.opacity(0.1)
        }
        return isSurface ? systemBackground : (isTabs ? .secondary.opacity(0.12) : .clear)
    }

    private var defaultForeground: Color {
        if model.kind == .bubble && model.property(.variant)?.stringValue == "primary" {
            return .white
        }
        if model.kind == .alert && model.property(.variant)?.stringValue == "destructive" {
            return .red
        }
        return .primary
    }

    private var systemBackground: Color {
        LUIThemeColorResolver.systemBackground
    }
}

private struct LUIOptionalForegroundModifier: ViewModifier {
    var usesSecondaryStyle = false
    let foreground: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if usesSecondaryStyle {
            content.foregroundStyle(.secondary).environment(\.luiTextForeground, .secondary)
        } else if let foreground {
            content.foregroundStyle(foreground).environment(\.luiTextForeground, foreground)
        } else {
            content
        }
    }
}

enum LUISplitGeometry {
    static func firstPaneWidth(
        value: Double, absolute: Bool, available: Double,
        firstMinimum: Double, secondMinimum: Double
    ) -> Double {
        guard available > 0, available.isFinite else { return 0 }
        if !absolute {
            return available * effectiveFraction(value: value, available: available,
                firstMinimum: firstMinimum, secondMinimum: secondMinimum)
        }
        let low = max(firstMinimum, 0)
        let high = max(available - max(secondMinimum, 0), 0)
        if low > high {
            return available * low / max(low + max(secondMinimum, 0), 1)
        }
        return min(max(value.isFinite ? value : 0, low), high)
    }

    static func effectiveFraction(
        value: Double,
        available: Double,
        firstMinimum: Double,
        secondMinimum: Double
    ) -> Double {
        guard available > 0, available.isFinite else { return 0.5 }
        let base = value.isFinite && value > 0 ? min(value, 1) : 0.5
        let low = max(firstMinimum, 0) / available
        let high = 1 - (max(secondMinimum, 0) / available)
        if low > high {
            return low / max(low + (1 - high), 0.0001)
        }
        return min(max(base, low), high)
    }
}

struct LUISplitFractionState: Equatable {
    private(set) var sourceFraction: Double
    private(set) var fraction: Double

    init(sourceFraction: Double) {
        let normalized = Self.normalized(sourceFraction)
        self.sourceFraction = sourceFraction
        fraction = normalized
    }

    mutating func applyUserFraction(_ value: Double) {
        fraction = Self.normalized(value)
    }

    mutating func reconcile(sourceFraction: Double) {
        if sourceFraction == self.sourceFraction { return }
        self.sourceFraction = sourceFraction
        if abs(Self.normalized(sourceFraction) - fraction) > 0.000_001 {
            fraction = Self.normalized(sourceFraction)
        }
    }

    private static func normalized(_ value: Double) -> Double {
        value.isFinite && value > 0 ? min(value, 1) : 0.5
    }
}

private struct LUISplitPaneProposal: Equatable {
    let nodeID: Int
    let width: CGFloat
}

private struct LUISplitPaneProposalKey: EnvironmentKey {
    static let defaultValue: LUISplitPaneProposal? = nil
}

private extension EnvironmentValues {
    var luiSplitPaneProposal: LUISplitPaneProposal? {
        get { self[LUISplitPaneProposalKey.self] }
        set { self[LUISplitPaneProposalKey.self] = newValue }
    }
}

#if os(macOS)
private struct LUISidebarProposal: Equatable {
    let available: CGFloat
    let sourceFraction: Double
}

// A pending model-driven width push: consumed once by
// `LUISidebarWidthApplier`, which positions the backing NSSplitView through
// its public API. Request identity replaces or cancels stale pushes; a
// pending request outlives unrelated retained updates.
private struct LUISplitWidthRequest: Equatable {
    let width: CGFloat
    let serial: Int
}

// Observe the native pane, not the sidebar content: a child's max-width can
// stop changing while the system divider continues to move.
private final class LUISidebarWidthProbe: NSView {
    var onWidthChanged: ((CGFloat) -> Void)?
    var isActive = true
    private weak var split: NSSplitView?
    private var lastWidth: CGFloat?

    override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); connect() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); connect() }
    override func layout() { super.layout(); connect() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func connect() {
        let next = window != nil && isActive ? luiEnclosingSplitView : nil
        guard split !== next else { return }
        disconnect()
        guard let next else { return }
        split = next
        lastWidth = next.arrangedSubviews.first?.frame.width
        NotificationCenter.default.addObserver(self, selector: #selector(paneResized(_:)),
            name: NSSplitView.didResizeSubviewsNotification, object: next)
    }

    func disconnect() {
        NotificationCenter.default.removeObserver(self, name: NSSplitView.didResizeSubviewsNotification,
            object: nil)
        split = nil
        lastWidth = nil
    }

    @objc private func paneResized(_ notification: Notification) {
        guard isActive, let split,
              notification.object as? NSSplitView === split,
              split === luiEnclosingSplitView, split.isVertical,
              split.arrangedSubviews.count == 2,
              let sidebar = split.arrangedSubviews.first,
              isDescendant(of: sidebar) else { return }
        let width = sidebar.frame.width
        let previous = lastWidth
        lastWidth = width
        // Seeding and height-only layout changes are not width changes.
        guard width > 0, let previous, previous > 0, abs(width - previous) > 0.5 else { return }
        onWidthChanged?(width)
    }

    deinit { NotificationCenter.default.removeObserver(self) }
}

// Applies a model-driven sidebar width through the backing NSSplitView's
// public `setPosition` — the SwiftUI `ideal:` width only seeds the column
// on first appearance, and pinning `min`/`max` would lock the native
// divider. One request produces exactly one apply, so completion is
// bounded and the flexible bounds keep drags working throughout.
private struct LUISidebarWidthApplier: NSViewRepresentable {
    let request: LUISplitWidthRequest?
    // Whether `request` is still the view's current pending request (nil
    // after collapse/a newer push). Checked again inside the deferred apply
    // so a stale request never touches the split.
    let isCurrent: (LUISplitWidthRequest) -> Bool
    let onWidthChanged: (CGFloat) -> Void
    // Completion: `actual` is the rendered width, or 0 when the request
    // could not be resolved (unmounted/unavailable) and must be dropped.
    let onApplied: (LUISplitWidthRequest, CGFloat) -> Void

    func makeNSView(context: Context) -> LUISidebarWidthProbe { LUISidebarWidthProbe() }

    func updateNSView(_ nsView: LUISidebarWidthProbe, context: Context) {
        nsView.onWidthChanged = onWidthChanged
        // Defer one runloop so the split finishes its own layout pass
        // before the position is applied.
        DispatchQueue.main.async {
            guard nsView.isActive else { return }
            nsView.connect()
            guard let request, isCurrent(request) else { return }
            // SwiftUI adds non-pane chrome as ordinary subviews; only
            // arrangedSubviews identifies the public split panes.
            guard let splitView = nsView.luiEnclosingSplitView,
                  splitView.isVertical,
                  splitView.arrangedSubviews.count == 2,
                  let sidebar = splitView.arrangedSubviews.first,
                  nsView.isDescendant(of: sidebar) else {
                onApplied(request, 0)
                return
            }
            splitView.setPosition(request.width, ofDividerAt: 0)
            splitView.layoutSubtreeIfNeeded()
            onApplied(request, sidebar.frame.width)
        }
    }

    static func dismantleNSView(_ nsView: LUISidebarWidthProbe, coordinator: ()) {
        nsView.isActive = false
        nsView.onWidthChanged = nil
        nsView.disconnect()
    }
}

private extension NSView {
    var luiEnclosingSplitView: NSSplitView? {
        var view = superview
        while let current = view {
            if let split = current as? NSSplitView { return split }
            view = current.superview
        }
        return nil
    }
}
#endif

private struct LUISplitView: View {
    // Fractions at or below this share render the first pane as collapsed
    // (the model can't express literal zero — values <= 0 normalize to the
    // unset default — so a collapsed dock reads as a hairline fraction).
    private static let collapsedFraction: Double = 0.0001
    // At or above this share the second pane is effectively gone; a
    // NavigationSplitView can never hide its detail column, so the split
    // permanently falls back to the manual layout (one-way latch — a split
    // that collapses its second pane is a right-dock shape NavSplit can't
    // render in any state).
    private static let detailCollapseFraction: Double = 0.98

    let model: LUINodeModel
    let backend: LUIAppleBackend
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.luiInsideScroll) private var insideScroll
    @State private var fractionState: LUISplitFractionState
    @State private var absoluteWidth: Double?
    @State private var dragStartFraction: Double?
    @State private var columnVisibility: NavigationSplitViewVisibility
    @State private var navSplitEligible: Bool
    #if os(macOS)
    @Environment(\.luiSplitPaneProposal) private var paneProposal
    // On macOS the column uses the `min:ideal:max:` width overload so the
    // system divider stays draggable. `ideal:` only takes effect when the
    // column first appears, so a model-driven width push instead goes
    // through `LUISidebarWidthApplier` (`requestedWidth`), which positions
    // the backing NSSplitView once per push. `appliedWidth` is the last rendered width
    // in points — driven by the model fraction on appearance, by model
    // pushes, and by user drags. Holding it in points (rather than deriving
    // it as fraction * width on every layout) is what keeps the sidebar at
    // an absolute width while the window resizes, matching the
    // docked-sidebar idiom of `prominentDetail`.
    @State private var appliedWidth: CGFloat?
    @State private var appliedFraction: Double?
    @State private var lastAvailable: CGFloat = 0
    // Non-nil until `LUISidebarWidthApplier` applies (or a newer push,
    // collapse or unmount drops) a model-driven width request. It
    // never feeds the column bounds, so the native divider always drags.
    @State private var requestedWidth: LUISplitWidthRequest?
    #endif

    init(model: LUINodeModel, backend: LUIAppleBackend) {
        self.model = model
        self.backend = backend
        _absoluteWidth = State(initialValue: model.splitFirstPaneWidth.map { model.splitResizeOrigin ?? $0 })
        let initialFraction = model.splitResizeOrigin ?? model.splitFraction
        _fractionState = State(
            initialValue: LUISplitFractionState(sourceFraction: initialFraction)
        )
        _columnVisibility = State(
            initialValue:
                initialFraction <= Self.collapsedFraction
                ? .detailOnly : .doubleColumn
        )
        _navSplitEligible = State(
            initialValue: initialFraction < Self.detailCollapseFraction)
    }

    var body: some View {
        splitContent
            .onAppear { reconcile(sourceFraction: model.splitFraction) }
            .onAppear { withAnimation(splitAnimation) { absoluteWidth = model.splitFirstPaneWidth } }
            .onChange(of: model.splitFirstPaneWidth) { _, value in
                withAnimation(splitAnimation) { absoluteWidth = value }
            }
            .onChange(of: model.splitFraction) { _, value in
                reconcile(sourceFraction: value)
            }
            .onChange(of: columnVisibility) { _, visibility in
                #if os(macOS)
                // A collapse or reopen supersedes any pending width push.
                requestedWidth = nil
                #endif
                if visibility == .detailOnly,
                   fractionState.fraction > Self.collapsedFraction {
                    // The column was collapsed through chrome (toolbar
                    // toggle / pressure); report the hairline fraction so
                    // the model sees the same collapsed state a drag to
                    // zero would have produced.
                    try? backend.performValueChange(
                        node: model.id,
                        value: Self.collapsedFraction
                    )
                    return
                }
                #if os(macOS)
                // A chrome-driven reopen while the model still reports the
                // collapsed fraction reports the rendered width so the
                // model learns the user reopened the column. The chrome
                // toggle commits `.all` rather than `.doubleColumn`.
                if visibility != .detailOnly,
                   fractionState.fraction <= Self.collapsedFraction,
                   let appliedWidth, lastAvailable > 0 {
                    let fraction = Double(appliedWidth / lastAvailable)
                    fractionState.applyUserFraction(fraction)
                    appliedFraction = fraction
                    try? backend.performValueChange(
                        node: model.id,
                        value: fraction
                    )
                }
                #endif
            }
    }

    @ViewBuilder
    private var splitContent: some View {
        // NavigationSplitView owns a ScrollView; nested inside scrolling
        // content it fails to lay out, so the manual layout renders instead.
        if insideScroll || model.splitFirstPaneWidth != nil || model.property(.resizeHandleWidth) != nil
            || model.property(.resizeHandleOffset) != nil {
            manualSplit
        } else if navSplitEligible {
            // The split renders as a NavigationSplitView so the divider,
            // collapse behavior, and column chrome are system-provided. The
            // model fraction maps onto the sidebar column's ideal width.
            navSplit
        } else {
            manualSplit
        }
    }

    private var navSplit: some View {
        let firstID = model.children.first
        let secondID = model.children.dropFirst().first
        let firstModel = firstID.flatMap(backend.model(id:))
        let secondModel = secondID.flatMap(backend.model(id:))
        #if os(macOS)
        let proposedWidth = paneProposal.flatMap { $0.nodeID == model.id ? $0.width : nil }
        let sourceFraction = model.splitFraction
        #endif
        return GeometryReader { geometry in
            NavigationSplitView(columnVisibility: $columnVisibility) {
                Group {
                    if let firstID {
                        LUIAnyNodeView(nodeID: firstID, backend: backend).equatable()
                    }
                }
                .background {
                    #if os(iOS)
                    // iOS observes the rendered column. macOS observes the
                    // native arranged pane below, independently of content caps.
                    GeometryReader { columnGeometry in
                        Color.clear.onChange(of: columnGeometry.size.width) { _, width in
                            guard width > 0, geometry.size.width > 0,
                                  columnVisibility != .detailOnly
                            else { return }
                            let fraction = Double(width / geometry.size.width)
                            guard abs(fraction - fractionState.fraction) > 0.005 else {
                                return
                            }
                            try? backend.performValueChange(
                                node: model.id,
                                value: fraction
                            )
                        }
                    }
                    #endif
                }
                #if os(iOS)
                .navigationSplitViewColumnWidth(
                    min: firstModel?.surfaceMinWidth.map(CGFloat.init),
                    ideal: sidebarWidth(
                        available: geometry.size.width,
                        firstModel: firstModel,
                        secondModel: secondModel
                    ),
                    max: secondModel?.surfaceMinWidth.map {
                        max(geometry.size.width - CGFloat($0), 0)
                    }
                )
                #else
                // The bounds stay flexible so the system divider drags
                // natively; `ideal:` only seeds the width on the column's
                // first appearance. Model-driven width changes land through
                // `LUISidebarWidthApplier` below.
                .navigationSplitViewColumnWidth(
                    min: firstModel?.surfaceMinWidth.map(CGFloat.init),
                    ideal: appliedWidth ?? sidebarWidth(
                        available: geometry.size.width,
                        firstModel: firstModel,
                        secondModel: secondModel
                    ),
                    max: secondModel?.surfaceMinWidth.map {
                        max(geometry.size.width - CGFloat($0), 0)
                    }
                )
                #endif
                #if os(macOS)
                .background(
                    LUISidebarWidthApplier(
                        request: requestedWidth,
                        isCurrent: { requestedWidth == $0 && backend.model(id: model.id) === model },
                        onWidthChanged: { width in
                            guard backend.model(id: model.id) === model, requestedWidth == nil,
                                  width > 0, geometry.size.width > 0,
                                  columnVisibility != .detailOnly else { return }
                            let coherent = lastAvailable > 0 ? lastAvailable : geometry.size.width
                            let fraction = Double(width / max(coherent, 1))
                            guard abs(fraction - fractionState.fraction) > 0.005 else { return }
                            fractionState.applyUserFraction(fraction)
                            appliedWidth = width
                            appliedFraction = fraction
                            try? backend.performValueChange(node: model.id, value: fraction)
                        }
                    ) { request, actual in
                        // Only the still-current request consumes the
                        // result; a stale request was superseded by a newer
                        // push whose own apply wins. Unresolved requests
                        // (actual == 0) are dropped, not fabricated.
                        guard requestedWidth == request, backend.model(id: model.id) === model else { return }
                        requestedWidth = nil
                        guard actual > 0 else { return }
                        // Programmatic applies only update rendered state;
                        // model pushes do not echo back as value changes.
                        let available = lastAvailable > 0
                            ? lastAvailable : geometry.size.width
                        let fraction = Double(actual / max(available, 1))
                        fractionState.applyUserFraction(fraction)
                        appliedWidth = actual
                        appliedFraction = fraction
                    }
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                )
                #endif
            } detail: {
                if let secondID {
                    LUIAnyNodeView(nodeID: secondID, backend: backend).equatable()
                }
            }
            #if os(macOS)
            .onGeometryChange(for: LUISidebarProposal.self) { proxy in
                // A manual parent already knows its target pane proposal,
                // even while SwiftUI still measures the previous frame (or
                // an intermediate animation frame). Scope it to this direct
                // child so it cannot leak into a more deeply nested split.
                let available = proposedWidth ?? proxy.size.width
                return LUISidebarProposal(available: available, sourceFraction: sourceFraction)
            } action: { proposal in
                guard proposal.available > 0 else { return }
                lastAvailable = proposal.available
                // Layout supplies the width and retained fraction together.
                // A model onChange can run before an outer split's new
                // proposal arrives; multiplying it by lastAvailable would
                // permanently cache a width from two different layouts.
                if appliedFraction != proposal.sourceFraction {
                    let hadApplied = appliedFraction != nil
                    appliedFraction = proposal.sourceFraction
                    if proposal.sourceFraction > Self.collapsedFraction {
                        let target = proposal.available * CGFloat(LUISplitGeometry.effectiveFraction(
                            value: proposal.sourceFraction, available: Double(proposal.available),
                            firstMinimum: Double(firstModel?.surfaceMinWidth ?? 0),
                            secondMinimum: Double(secondModel?.surfaceMinWidth ?? 0)))
                        // Clamp into the declared bounds. AppKit may impose
                        // further constraints; completion reads its result.
                        let lower = firstModel?.surfaceMinWidth.map(CGFloat.init) ?? 0
                        let upper = secondModel?.surfaceMinWidth.map {
                            max(proposal.available - CGFloat($0), 0)
                        } ?? proposal.available
                        let clamped = min(max(target, lower), max(upper, lower))
                        withAnimation(splitAnimation) {
                            // Only request a native apply for a real width
                            // change: the first proposal just seeds `ideal:`,
                            // and an already-rendered target needs no apply.
                            if hadApplied, abs(clamped - (appliedWidth ?? .greatestFiniteMagnitude)) > 2 {
                                requestedWidth = LUISplitWidthRequest(
                                    width: clamped, serial: model.revision)
                            }
                            appliedWidth = clamped
                        }
                    } else {
                        requestedWidth = nil
                    }
                } else if let request = requestedWidth {
                    // The available width moved while a request is pending
                    // (e.g. window resize): re-clamp the target into the
                    // new bounds so the apply lands inside them.
                    let lower = firstModel?.surfaceMinWidth.map(CGFloat.init) ?? 0
                    let upper = secondModel?.surfaceMinWidth.map {
                        max(proposal.available - CGFloat($0), 0)
                    } ?? proposal.available
                    let reclamped = min(max(request.width, lower), max(upper, lower))
                    if reclamped != request.width {
                        requestedWidth = LUISplitWidthRequest(
                            width: reclamped, serial: request.serial)
                    }
                }
            }
            .onDisappear { requestedWidth = nil }
            // On macOS the detail stays prominent so a docked sidebar keeps
            // its width while the window resizes and collapses first under
            // space pressure; iOS keeps the established balanced style.
            .navigationSplitViewStyle(.prominentDetail)
            #else
            .navigationSplitViewStyle(.balanced)
            #endif
        }
    }

    private func sidebarWidth(
        available: CGFloat,
        firstModel: LUINodeModel?,
        secondModel: LUINodeModel?
    ) -> CGFloat {
        let fraction = LUISplitGeometry.effectiveFraction(
            value: fractionState.fraction,
            available: Double(available),
            firstMinimum: Double(firstModel?.surfaceMinWidth ?? 0),
            secondMinimum: Double(secondModel?.surfaceMinWidth ?? 0)
        )
        return available * CGFloat(fraction)
    }

    private var manualSplit: some View {
        GeometryReader { geometry in
            let gap = max(CGFloat(model.splitGap), 0)
            let handleWidth = model.property(.resizeHandleWidth)?.intValue.map(CGFloat.init)
                ?? (gap > 0 ? gap : 3)
            let handleOffset = CGFloat(model.property(.resizeHandleOffset)?.doubleValue ?? 0)
            let available = max(geometry.size.width - gap, 0)
            let firstID = model.children.first
            let secondID = model.children.dropFirst().first
            let firstModel = firstID.flatMap(backend.model(id:))
            let secondModel = secondID.flatMap(backend.model(id:))
            let firstWidth = CGFloat(LUISplitGeometry.firstPaneWidth(
                value: absoluteWidth ?? fractionState.fraction,
                absolute: model.splitFirstPaneWidth != nil,
                available: Double(available),
                firstMinimum: Double(firstModel?.surfaceMinWidth ?? 0),
                secondMinimum: Double(secondModel?.surfaceMinWidth ?? 0)
            ))
            let fraction = Double(firstWidth / max(available, 1))
            let secondWidth = available - firstWidth
            // A retained push is already authoritative before this split's
            // onChange reconciles its local animation/drag state. Descendant
            // native columns need that target, not an intermediate frame.
            let targetFraction = fractionState.sourceFraction == model.splitFraction
                ? fractionState.fraction : model.splitFraction
            let targetFirstWidth = CGFloat(LUISplitGeometry.firstPaneWidth(
                value: model.splitFirstPaneWidth ?? targetFraction,
                absolute: model.splitFirstPaneWidth != nil, available: Double(available),
                firstMinimum: Double(firstModel?.surfaceMinWidth ?? 0),
                secondMinimum: Double(secondModel?.surfaceMinWidth ?? 0)))

            ZStack(alignment: .leading) {
                HStack(spacing: gap) {
                    if let firstID {
                        LUIAnyNodeView(nodeID: firstID, backend: backend).equatable()
                            .environment(\.luiSplitPaneProposal, LUISplitPaneProposal(nodeID: firstID, width: targetFirstWidth))
                            .frame(width: firstWidth)
                    }
                    if let secondID {
                        LUIAnyNodeView(nodeID: secondID, backend: backend).equatable()
                            .environment(\.luiSplitPaneProposal, LUISplitPaneProposal(nodeID: secondID, width: available - targetFirstWidth))
                            .frame(width: secondWidth)
                    }
                }

                if firstWidth > 0, secondWidth > 0, handleWidth > 0 {
                    Color.clear
                        .frame(width: handleWidth, height: geometry.size.height)
                        .contentShape(Rectangle())
                        .offset(x: firstWidth + gap / 2 - handleWidth / 2 + handleOffset)
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    let start = dragStartFraction ?? fraction
                                    dragStartFraction = start
                                    updateFraction(
                                        start + Double(value.translation.width / max(available, 1)),
                                        available: available,
                                        firstMinimum: firstModel?.surfaceMinWidth ?? 0,
                                        secondMinimum: secondModel?.surfaceMinWidth ?? 0
                                    )
                                }
                                .onEnded { _ in dragStartFraction = nil }
                        )
                        .focusable()
                        .onKeyPress(.leftArrow) {
                            adjust(
                                by: -0.05,
                                available: available,
                                firstMinimum: firstModel?.surfaceMinWidth ?? 0,
                                secondMinimum: secondModel?.surfaceMinWidth ?? 0
                            )
                        }
                        .onKeyPress(.rightArrow) {
                            adjust(
                                by: 0.05,
                                available: available,
                                firstMinimum: firstModel?.surfaceMinWidth ?? 0,
                                secondMinimum: secondModel?.surfaceMinWidth ?? 0
                            )
                        }
                        .accessibilityElement()
                        .accessibilityLabel(
                            Text("\(model.property(.accessibilityLabel)?.stringValue ?? "Split") divider")
                        )
                        .accessibilityValue(Text("\(Int((fraction * 100).rounded()))%"))
                        .accessibilityAdjustableAction { direction in
                            _ = adjust(
                                by: direction == .increment ? 0.05 : -0.05,
                                available: available,
                                firstMinimum: firstModel?.surfaceMinWidth ?? 0,
                                secondMinimum: secondModel?.surfaceMinWidth ?? 0
                            )
                        }
                }
            }
        }
    }

    private var splitAnimation: Animation? {
        guard !reduceMotion, model.splitResizeDuration > 0 else { return nil }
        let duration = Double(model.splitResizeDuration) / 1_000
        switch model.splitResizeEasing {
        case "linear": return .linear(duration: duration)
        case "emphasized": return .timingCurve(0.2, 0, 0, 1, duration: duration)
        case "spring": return .spring(duration: duration, bounce: 0.25)
        default: return .easeInOut(duration: duration)
        }
    }

    private func reconcile(sourceFraction: Double) {
        withAnimation(splitAnimation) {
            fractionState.reconcile(sourceFraction: sourceFraction)
            if fractionState.fraction >= Self.detailCollapseFraction {
                navSplitEligible = false
            } else {
                columnVisibility =
                    fractionState.fraction <= Self.collapsedFraction
                    ? .detailOnly : .doubleColumn
            }
        }
    }

    private func adjust(
        by delta: Double,
        available: CGFloat,
        firstMinimum: Int,
        secondMinimum: Int
    ) -> KeyPress.Result {
        updateFraction(
            (absoluteWidth.map { $0 / Double(max(available, 1)) } ?? fractionState.fraction) + delta,
            available: available,
            firstMinimum: firstMinimum,
            secondMinimum: secondMinimum
        )
        return .handled
    }

    private func updateFraction(
        _ value: Double,
        available: CGFloat,
        firstMinimum: Int,
        secondMinimum: Int
    ) {
        let width = LUISplitGeometry.firstPaneWidth(
            value: model.splitFirstPaneWidth != nil ? value * Double(available) : value,
            absolute: model.splitFirstPaneWidth != nil,
            available: Double(available),
            firstMinimum: Double(firstMinimum),
            secondMinimum: Double(secondMinimum)
        )
        let effective = width / Double(max(available, 1))
        fractionState.applyUserFraction(effective)
        if model.splitFirstPaneWidth != nil { absoluteWidth = width }
        #if os(macOS)
        appliedWidth = available * CGFloat(effective)
        appliedFraction = effective
        #endif
        try? backend.performValueChange(node: model.id, value: model.splitFirstPaneWidth != nil ? width : effective)
    }
}

struct LUIResizableWidthState: Equatable {
    private(set) var sourceWidth: Int?
    private(set) var minimumWidth: Int?
    private(set) var maximumWidth: Int?
    private(set) var width: CGFloat?

    init(sourceWidth: Int?, minimumWidth: Int?, maximumWidth: Int?) {
        self.sourceWidth = sourceWidth
        self.minimumWidth = minimumWidth
        self.maximumWidth = maximumWidth
        width = Self.clamp(sourceWidth.map(CGFloat.init), minimumWidth, maximumWidth)
    }

    mutating func reconcile(
        sourceWidth: Int?,
        minimumWidth: Int?,
        maximumWidth: Int?
    ) {
        let sourceChanged = self.sourceWidth != sourceWidth
        self.sourceWidth = sourceWidth
        self.minimumWidth = minimumWidth
        self.maximumWidth = maximumWidth
        width = Self.clamp(
            sourceChanged ? sourceWidth.map(CGFloat.init) : width,
            minimumWidth,
            maximumWidth
        )
    }

    mutating func drag(by delta: CGFloat, fallbackWidth: CGFloat) {
        width = Self.clamp((width ?? fallbackWidth) + delta, minimumWidth, maximumWidth)
    }

    private static func clamp(_ width: CGFloat?, _ minimum: Int?, _ maximum: Int?) -> CGFloat? {
        guard var width else { return nil }
        if let minimum { width = max(width, CGFloat(minimum)) }
        if let maximum { width = min(width, CGFloat(maximum)) }
        return width
    }
}

private struct LUIResizableView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    @State private var widthState: LUIResizableWidthState
    @State private var previousTranslation: CGFloat = 0

    init(model: LUINodeModel, backend: LUIAppleBackend) {
        self.model = model
        self.backend = backend
        _widthState = State(
            initialValue: LUIResizableWidthState(
                sourceWidth: model.surfaceWidth,
                minimumWidth: model.surfaceMinWidth,
                maximumWidth: model.surfaceMaxWidth
            )
        )
    }

    var body: some View {
        ZStack {
            ForEach(model.children, id: \.self) { childID in
                LUIAnyNodeView(nodeID: childID, backend: backend).equatable()
            }
        }
        .modifier(LUISurfaceModifier(model: model, backend: backend))
        .frame(width: widthState.width)
        .overlay(alignment: .trailing) {
            GeometryReader { geometry in
                Color.clear
                    .frame(width: 12)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                let delta = value.translation.width - previousTranslation
                                previousTranslation = value.translation.width
                                widthState.drag(by: delta, fallbackWidth: geometry.size.width)
                            }
                            .onEnded { _ in previousTranslation = 0 }
                    )
                    .disabled(!model.isEnabled)
            }
        }
        .accessibilityLabel(model.property(.accessibilityLabel)?.stringValue ?? "Resizable")
        .accessibilityAdjustableAction { direction in
            widthState.drag(
                by: direction == .increment ? 16 : -16,
                fallbackWidth: CGFloat(model.surfaceWidth ?? model.surfaceMinWidth ?? 0)
            )
        }
        .onChange(of: model.surfaceWidth) { _, value in reconcile(sourceWidth: value) }
        .onChange(of: model.surfaceMinWidth) { _, _ in reconcile(sourceWidth: model.surfaceWidth) }
        .onChange(of: model.surfaceMaxWidth) { _, _ in reconcile(sourceWidth: model.surfaceWidth) }
    }

    private func reconcile(sourceWidth: Int?) {
        widthState.reconcile(
            sourceWidth: sourceWidth,
            minimumWidth: model.surfaceMinWidth,
            maximumWidth: model.surfaceMaxWidth
        )
    }
}

struct LUIOptionalAccessibilityHintModifier: ViewModifier {
    let hint: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let hint {
            content.accessibilityHint(Text(verbatim: hint))
        } else {
            content
        }
    }
}

private struct LUIOptionalAccessibilityIdentifierModifier: ViewModifier {
    let identifier: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

private struct LUIOptionalAccessibilityValueModifier: ViewModifier {
    let value: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 15.0, iOS 18.0, *) {
            content.accessibilityValue(Text(value ?? ""), isEnabled: value != nil)
        } else {
            content.accessibilityValue(Text(value ?? ""))
        }
    }
}

private struct LUIAccessibilityModifier: ViewModifier {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    var preservesContainedChildren = true

    @ViewBuilder
    func body(content: Content) -> some View {
        let label = model.accessibilityLabel(in: backend)
        let value = model.accessibilityValue(in: backend)
        let hint = model.accessibilityHint(in: backend)
        let identifier = model.accessibilityIdentifier(in: backend)
        let containmentIdentifier = identifier ?? label
        let accessibleContent = content.modifier(
            LUIAccessibilityContainmentModifier(
                containsChildren: preservesContainedChildren && LUIAccessibilityPolicy.shouldContainChildren(
                    hasChildren: !model.children.isEmpty,
                    identifier: containmentIdentifier
                )
            )
        )
        .modifier(LUIAppearanceTraceModifier(identifier: containmentIdentifier))
        let valuedContent = accessibleContent.modifier(
            LUIOptionalAccessibilityValueModifier(value: value)
        )
        if let label, let hint, let identifier {
            valuedContent
                .accessibilityLabel(Text(label))
                .accessibilityHint(Text(hint))
                .accessibilityIdentifier(identifier)
        } else if let label, let identifier {
            valuedContent
                .accessibilityLabel(Text(label))
                .accessibilityIdentifier(identifier)
        } else if let label, let hint {
            valuedContent
                .accessibilityLabel(Text(label))
                .accessibilityHint(Text(hint))
        } else if let label {
            valuedContent.accessibilityLabel(Text(label))
        } else if let identifier {
            valuedContent.accessibilityIdentifier(identifier)
        } else if let hint {
            valuedContent.accessibilityHint(Text(hint))
        } else {
            valuedContent
        }
    }
}

private struct LUIAppearanceTraceModifier: ViewModifier {
    let identifier: String?
    private static let target = ProcessInfo.processInfo.environment["LUI_TRACE_APPEAR_IDENTIFIER"]

    @ViewBuilder func body(content: Content) -> some View {
        if let identifier, identifier == Self.target {
            content.onAppear {
                print(String(format: "LUI_APPEAR_METRIC identifier=%@ timestamp=%.6f", identifier, Date().timeIntervalSince1970))
            }
        } else {
            content
        }
    }
}

private struct LUIAccessibilityContainmentModifier: ViewModifier {
    let containsChildren: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if containsChildren {
            content.accessibilityElement(children: .contain)
        } else {
            content
        }
    }
}

/// Indeterminate spinner backed by the platform activity indicator instead of
/// `ProgressView`: inside `List`/`Form` cells the SwiftUI progress view keeps
/// invalidating the collection layout and can pin the main thread at 100%.
private struct LUIActivitySpinnerView: View {
    let style: LUISpinnerStyle

    var body: some View {
        #if os(iOS)
        IOSActivityIndicator(style: style)
        #else
        MacActivityIndicator(style: style)
        #endif
    }
}

#if os(iOS)
private struct IOSActivityIndicator: UIViewRepresentable {
    let style: LUISpinnerStyle

    func makeUIView(context: Context) -> UIActivityIndicatorView {
        let view = UIActivityIndicatorView(style: style == .large ? .large : .medium)
        view.startAnimating()
        return view
    }

    func updateUIView(_ uiView: UIActivityIndicatorView, context: Context) {}
}
#else
private struct MacActivityIndicator: NSViewRepresentable {
    let style: LUISpinnerStyle

    func makeNSView(context: Context) -> NSProgressIndicator {
        let view = NSProgressIndicator()
        view.style = .spinning
        view.controlSize = style == .large ? .large : .regular
        view.isIndeterminate = true
        view.isDisplayedWhenStopped = false
        view.startAnimation(nil)
        return view
    }

    func updateNSView(_ nsView: NSProgressIndicator, context: Context) {}
}
#endif
