import SwiftUI
#if os(iOS)
import UIKit
#endif

#if os(iOS)
@MainActor
enum LUIDrawerScrollInteractionPolicy {
    static func defersToHorizontalScroll(from view: UIView?) -> Bool {
        var candidate = view
        while let current = candidate {
            if let scroll = current as? UIScrollView, scroll.isScrollEnabled,
               scroll.contentSize.width + scroll.adjustedContentInset.left
                + scroll.adjustedContentInset.right > scroll.bounds.width + 1 {
                return true
            }
            candidate = current.superview
        }
        return false
    }
}

private final class LUIDrawerPanelController: UIViewController {
    let hostingController = UIHostingController(rootView: AnyView(EmptyView()))

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        hostingController.safeAreaRegions = []
        addChild(hostingController)
        attachContent()
        hostingController.didMove(toParent: self)
    }

    func setPanelVisible(_ isVisible: Bool) {
        if isVisible {
            attachContent()
        } else {
            // Hidden hosting views can retain virtual accessibility proxies in the window.
            hostingController.view.removeFromSuperview()
        }
        view.isHidden = !isVisible
    }

    private func attachContent() {
        let contentView = hostingController.view!
        guard contentView.superview !== view else { return }
        contentView.backgroundColor = .clear
        contentView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentView.topAnchor.constraint(equalTo: view.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }
}

private struct LUIDrawerPanelHost<Content: View>: UIViewControllerRepresentable {
    let isVisible: Bool
    let isAccessibilityHidden: Bool
    let content: Content

    func makeUIViewController(context: Context) -> LUIDrawerPanelController {
        let controller = LUIDrawerPanelController()
        controller.hostingController.rootView = rootView(context: context)
        updateVisibility(controller)
        return controller
    }

    func updateUIViewController(_ controller: LUIDrawerPanelController, context: Context) {
        controller.hostingController.rootView = rootView(context: context)
        updateVisibility(controller)
    }

    private func rootView(context: Context) -> AnyView {
        AnyView(content.environment(\.self, context.environment))
    }

    private func updateVisibility(_ controller: LUIDrawerPanelController) {
        controller.view.accessibilityElementsHidden = isAccessibilityHidden
        controller.setPanelVisible(isVisible)
    }
}
#endif

enum LUIDrawerGeometry {
    static func gestureIsEligible(
        enabled: Bool,
        translationX: Double,
        translationY: Double
    ) -> Bool {
        enabled && abs(translationX) >= 18 && abs(translationX) > abs(translationY) * 2
    }

    static func dragOffset(
        isPresented: Bool,
        translation: Double,
        width: Double
    ) -> Double {
        _ = width
        if isPresented {
            return min(0.0, translation)
        }
        return max(0.0, translation)
    }

    static func targetIsPresented(
        isPresented: Bool,
        translation: Double,
        predictedTranslation: Double,
        width: Double
    ) -> Bool {
        _ = translation
        let visibleWidth = (isPresented ? width : 0.0) + predictedTranslation
        return visibleWidth > width * 0.5
    }
}

struct LUIPinnedDrawerChromeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var luiPinnedDrawerChrome: Bool {
        get { self[LUIPinnedDrawerChromeKey.self] }
        set { self[LUIPinnedDrawerChromeKey.self] = newValue }
    }
}

/// Buttons tagged `drawer-toggle` in `style_class` opt into being suppressed
/// while the system supplies the drawer affordance (pinned split-view chrome).
enum LUIDrawerToggleMarker {
    static func isDrawerToggle(styleClass: String?) -> Bool {
        styleClass?.split(separator: " ").contains("drawer-toggle") == true
    }
}

enum LUIDrawerSafeAreaGeometry {
    static let mainPanelBottomInset: CGFloat = 0
}

enum LUIDrawerInteractionPolicy {
    static let shadowOpacity = 0.18
    static let transitionLockMilliseconds = 350
    static let usesNativeLogicalCompletion = true

    static func panelIsAccessibilityHidden(
        isPresented: Bool,
        isEnabled: Bool
    ) -> Bool {
        !isPresented || !isEnabled
    }

    static func disablesInteraction(
        isDragging: Bool,
        isAnimating: Bool,
        isGestureActive: Bool = false
    ) -> Bool {
        isDragging || isAnimating || isGestureActive
    }

    static func showsInteractionShield(
        isDragging: Bool,
        isAnimating: Bool,
        isGestureActive: Bool = false
    ) -> Bool {
        disablesInteraction(
            isDragging: isDragging,
            isAnimating: isAnimating,
            isGestureActive: isGestureActive
        )
    }

    static func contentControlsAreEnabled(
        isDragging: Bool,
        isAnimating: Bool,
        isGestureActive: Bool = false
    ) -> Bool {
        !disablesInteraction(
            isDragging: isDragging,
            isAnimating: isAnimating,
            isGestureActive: isGestureActive
        )
    }

    static func sidebarOpacity(progress: CGFloat) -> Double {
        0.35 + (0.65 * Double(progress))
    }

    static func mainCornerRadius(progress: CGFloat) -> CGFloat {
        52.0 * progress
    }
}


private struct LUIDrawerMotionPreferenceKey: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]

    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct LUIDrawerMotionProbe: View, Animatable {
    let id: Int
    var fraction: CGFloat

    nonisolated var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .preference(key: LUIDrawerMotionPreferenceKey.self, value: [id: fraction])
    }
}

struct LUIDrawerView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend

    @Environment(\.luiSemanticColors) private var semanticColors
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var presented: Bool
    @State private var hasRevealedPanel = false
    @State private var animatedFraction: CGFloat
    @State private var dragOffset: CGFloat = 0
    @State private var dragOrigin: CGFloat?
    @State private var isGestureActive = false
    @State private var rejectedGesture = false
    @State private var isAnimating = false
    @State private var transitionGeneration = 0
    @State private var windowSafeAreaTop: CGFloat = 0
    @State private var windowSafeAreaBottom: CGFloat = 0
    @State private var hasVerticalBarScene = false
    #if DEBUG
    @State private var transitionStartedAt = 0.0
    #endif

    init(model: LUINodeModel, backend: LUIAppleBackend) {
        self.model = model
        self.backend = backend
        _presented = State(initialValue: model.isSelected)
        _animatedFraction = State(initialValue: model.isSelected ? 1 : 0)
    }

    /// On regular-width windows (iPad, the iPhone Duo inner display) the panel
    /// pins beside the main content through `NavigationSplitView`, giving the
    /// system's own collapse control, gestures and column memory; compact
    /// widths keep the edge-swipe overlay drawer. Once the iOS 27.1 SDK is the
    /// build floor the fold-aware layout should map to `ArrangementView`.
    private var pinsSidebar: Bool {
        horizontalSizeClass == .regular
    }

    private var splitColumnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { presented ? .all : .detailOnly },
            set: { visibility in
                updatePresentation(visibility != .detailOnly)
            }
        )
    }

    var body: some View {
        GeometryReader { geometry in
            let width = min(
                CGFloat(model.property(.width)?.intValue ?? 360),
                geometry.size.width * (stationaryOverlay ? 0.8 : 0.79)
            )
            if pinsSidebar {
                pinnedBody(width: width, geometry: geometry)
            } else {
                overlayBody(width: width, geometry: geometry)
            }
        }
        .modifier(LUIDrawerFullScreenModifier())
        .modifier(LUIDrawerSafeAreaReaderModifier { top, bottom in
            windowSafeAreaTop = top
            windowSafeAreaBottom = bottom
        })
        #if os(iOS) && !targetEnvironment(macCatalyst) && canImport(SwiftUI, _version: 8.1)
        .background {
            if #available(iOS 27.1, *) {
                LUIDrawerVerticalBarSceneReader { hasVerticalBarScene = $0 }
            }
        }
        #endif
        .onDisappear {
            backend.setDrawerInteractionLocked(false, node: model.id)
        }
        .onChange(of: model.isSelected) { _, selected in
            guard selected != presented else { return }
            animatePresentation(selected)
        }
        .onChange(of: model.isEnabled) { _, enabled in
            if !enabled {
                dragOffset = 0
                isGestureActive = false
                rejectedGesture = false
                dragOrigin = nil
                if !isAnimating {
                    backend.setDrawerInteractionLocked(false, node: model.id)
                }
            }
        }
    }

    private var stationaryOverlay: Bool {
        model.property(.styleClass)?.stringValue?
            .split(separator: " ")
            .contains("drawer-stationary") == true
    }

    @ViewBuilder
    private func footerOverlay(geometry: GeometryProxy, opacity: Double, interactive: Bool) -> some View {
        if let footerID = model.children.dropFirst(2).first {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    LUIAnyNodeView(nodeID: footerID, backend: backend)
                }
                .frame(width: geometry.size.width, alignment: .trailing)
            }
            .frame(width: geometry.size.width, alignment: .trailing)
            .padding(.bottom, max(geometry.safeAreaInsets.bottom, windowSafeAreaBottom))
            .opacity(opacity)
            .allowsHitTesting(interactive)
            .accessibilityHidden(opacity <= 0)
            .zIndex(3)
        }
    }

    @ViewBuilder
    private func pinnedBody(width: CGFloat, geometry: GeometryProxy) -> some View {
        ZStack {
            NavigationSplitView(columnVisibility: splitColumnVisibility) {
            if let panelID = model.children.dropFirst().first {
                LUIAnyNodeView(nodeID: panelID, backend: backend)
                    .padding(.top, max(geometry.safeAreaInsets.top, windowSafeAreaTop))
                    .frame(maxHeight: .infinity, alignment: .leading)
                    .navigationSplitViewColumnWidth(
                        min: width * 0.8,
                        ideal: width,
                        max: width * 1.25
                    )
                    .accessibilityHidden(
                        LUIDrawerInteractionPolicy.panelIsAccessibilityHidden(
                            isPresented: presented,
                            isEnabled: model.isEnabled
                        )
                    )
            }
        } detail: {
            if let mainID = model.children.first {
                LUIAnyNodeView(nodeID: mainID, backend: backend)
                    .modifier(LUIDrawerMainSafeAreaModifier(
                        top: max(geometry.safeAreaInsets.top, windowSafeAreaTop),
                        bottom: LUIDrawerSafeAreaGeometry.mainPanelBottomInset
                    ))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(LUIDrawerMainSurfaceModifier(stationaryOverlay: stationaryOverlay))
                    // The split view's own collapse control replaces any
                    // in-content `drawer-toggle` button; compact widths leave
                    // the flag unset so the overlay keeps its toggle.
                    .environment(\.luiPinnedDrawerChrome, true)
            }
        }
            footerOverlay(geometry: geometry, opacity: presented ? 1 : 0, interactive: presented)
        }
    }

    @ViewBuilder
    private func overlayBody(width: CGFloat, geometry: GeometryProxy) -> some View {
        let rawVisibleWidth = max(
            CGFloat(0.0),
            (presented ? width : CGFloat(0.0)) + dragOffset
        )
        let visibleWidth = stationaryOverlay ? rawVisibleWidth : min(width, rawVisibleWidth)
        let progress = width > 0.0 ? visibleWidth / width : 0.0
        let visibleProgress = min(1.0, progress)
        let stationaryTravel = min(width, geometry.size.width * 0.38)
        let interactionFraction = stationaryOverlay ? animatedFraction : visibleProgress
        let coversMain = stationaryOverlay && (presented || interactionFraction > 0.001)
        let sidebarReady = !stationaryOverlay || (presented && interactionFraction > 0.95)
        let dismissLabel = model.accessibilityLabel(in: backend)
        let dismissIdentifier = model.accessibilityIdentifier(in: backend)
        let isDragging = abs(dragOffset) > 0.0
        let contentControlsEnabled =
            LUIDrawerInteractionPolicy.contentControlsAreEnabled(
                isDragging: isDragging,
                isAnimating: isAnimating,
                isGestureActive: isGestureActive
            )

        // Native scroll locking preserves the descendant SwiftUI environment,
        // so drawer transitions do not invalidate a long content tree.
        ZStack(alignment: .leading) {
            if stationaryOverlay {
                LUIDrawerMotionProbe(id: model.id, fraction: progress)
            }
                // Retain the panel after its first reveal so closing preserves its state.
                if (hasRevealedPanel || visibleWidth > 0),
                   let panelID = model.children.dropFirst().first {
                    retainedPanel(panelID: panelID, isVisible: visibleWidth > 0 || isAnimating, sidebarReady: sidebarReady)
                        .onAppear { hasRevealedPanel = true }
                        .padding(.top, max(geometry.safeAreaInsets.top, windowSafeAreaTop))
                        .frame(width: width)
                        .frame(maxHeight: CGFloat.infinity, alignment: Alignment.leading)
                        .background(Color.black.opacity(0.001))
                        .opacity(stationaryOverlay
                            ? Double(visibleProgress)
                            : LUIDrawerInteractionPolicy.sidebarOpacity(progress: progress))
                        .blur(radius: stationaryOverlay && !reduceTransparency && visibleProgress != 0
                            ? 10 * (1 - visibleProgress) * (1 - visibleProgress)
                            : 0)
                        .scaleEffect(stationaryOverlay || hasVerticalBarScene ? 1 : 0.96 + (0.04 * Double(progress)))
                        .offset(x: stationaryOverlay
                            ? (reduceMotion ? 0 : (progress - 1.0) * stationaryTravel)
                            : -(hasVerticalBarScene ? width : 20) * (1.0 - progress))
                        .zIndex(stationaryOverlay ? 2 : (hasVerticalBarScene ? 1 : 0))
                        .allowsHitTesting(sidebarReady && presented && contentControlsEnabled)
                        .accessibilityHidden(
                            !sidebarReady || LUIDrawerInteractionPolicy.panelIsAccessibilityHidden(
                                isPresented: presented,
                                isEnabled: model.isEnabled
                            )
                        )
                        .accessibilityAction(.escape) {
                            updatePresentation(false)
                        }
                }

                if let mainID = model.children.first {
                    LUIAnyNodeView(nodeID: mainID, backend: backend)
                        .modifier(LUIDrawerMainSafeAreaModifier(
                            top: stationaryOverlay ? 0 : max(geometry.safeAreaInsets.top, windowSafeAreaTop),
                            bottom: LUIDrawerSafeAreaGeometry.mainPanelBottomInset
                        ))
                        .frame(maxWidth: CGFloat.infinity, maxHeight: CGFloat.infinity)
                        .blur(radius: stationaryOverlay && !reduceTransparency ? 24 * visibleProgress : 0, opaque: true)
                        .modifier(LUIDrawerMainSurfaceModifier(stationaryOverlay: stationaryOverlay))
                        // Fade content toward the page background while preserving
                        // the surface color and the retained content subtree.
                        .overlay {
                            let dimColor = semanticColors["background"] ?? LUIThemeColorResolver.systemBackground
                            if stationaryOverlay {
                                Group {
                                    if reduceTransparency {
                                        dimColor
                                    } else {
                                        LinearGradient(
                                            colors: [dimColor.opacity(0.76), dimColor.opacity(0.40)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    }
                                }
                                .opacity(Double(visibleProgress))
                                .allowsHitTesting(false)
                            } else {
                                dimColor
                                    .opacity(0.5 * Double(progress))
                                    .allowsHitTesting(false)
                            }
                        }
                        .allowsHitTesting(stationaryOverlay ? !coversMain : contentControlsEnabled)
                        .accessibilityHidden(coversMain)
                        .overlay {
                            if presented {
                                Button {
                                    updatePresentation(false)
                                } label: {
                                    Color.black.opacity(0.001)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(dismissLabel ?? "Close sidebar")
                                .accessibilityIdentifier(dismissIdentifier ?? "button.sidebar.dismiss")
                                .accessibilityAction(.escape) {
                                    updatePresentation(false)
                                }
                                .allowsHitTesting(sidebarReady && contentControlsEnabled)
                            }
                        }
                        .clipShape(RoundedRectangle(
                            cornerRadius: stationaryOverlay ? 0 : LUIDrawerInteractionPolicy.mainCornerRadius(
                                progress: hasVerticalBarScene ? 0 : progress
                            )
                        ))
                        // Shadow the combined panel once so the translucent fade
                        // does not cast another shadow onto the content below it.
                        .compositingGroup()
                        .shadow(
                            color: Color.black.opacity(
                                stationaryOverlay ? 0 : LUIDrawerInteractionPolicy.shadowOpacity
                            ),
                            radius: 16,
                            x: -6
                        )
                        // Moving the native navigation container off the display
                        // edge makes the system relocate its vertical bars.
                        .offset(x: stationaryOverlay || hasVerticalBarScene ? 0 : visibleWidth)
                }

                footerOverlay(geometry: geometry, opacity: visibleProgress,
                              interactive: sidebarReady && presented && contentControlsEnabled)
                    .accessibilityHidden(stationaryOverlay && !sidebarReady)

                if LUIDrawerInteractionPolicy.showsInteractionShield(
                    isDragging: isDragging,
                    isAnimating: isAnimating,
                    isGestureActive: isGestureActive
                ) {
                    Color.black.opacity(0.001)
                        .frame(maxWidth: CGFloat.infinity, maxHeight: CGFloat.infinity)
                        .allowsHitTesting(true)
                        .accessibilityHidden(true)
                        .modifier(LUIDrawerInteractionShieldModifier())
                }
            }
            .onPreferenceChange(LUIDrawerMotionPreferenceKey.self) { fractions in
                if let fraction = fractions[model.id] {
                    animatedFraction = max(0, fraction)
                }
            }
            #if os(iOS)
            .background(LUIDrawerNativeInteraction(
                isEnabled: presented || model.isEnabled,
                isPresented: presented,
                isLocked: !contentControlsEnabled,
                rejectsNestedNavigation: stationaryOverlay,
                onChanged: { updateDrag(translation: $0, panelWidth: width, containerWidth: geometry.size.width) },
                onEnded: { translation, predicted in
                    finishDrag(translation: translation, predicted: predicted,
                               panelWidth: width, containerWidth: geometry.size.width)
                },
                onCancelled: {
                    animatePresentation(presented)
                    isGestureActive = false
                    rejectedGesture = false
                    dragOrigin = nil
                }
            ))
            .sensoryFeedback(.selection, trigger: presented)
            #else
            .simultaneousGesture(
                drawerGesture(width: width),
                isEnabled: presented || model.isEnabled
            )
            #endif
    }

    @ViewBuilder
    private func retainedPanel(panelID: Int, isVisible: Bool, sidebarReady: Bool) -> some View {
        #if os(iOS)
        LUIDrawerPanelHost(
            isVisible: isVisible,
            isAccessibilityHidden: !sidebarReady || LUIDrawerInteractionPolicy.panelIsAccessibilityHidden(
                isPresented: presented,
                isEnabled: model.isEnabled
            ),
            content: LUIAnyNodeView(nodeID: panelID, backend: backend)
        )
        #else
        LUIAnyNodeView(nodeID: panelID, backend: backend)
            .opacity(isVisible ? 1 : 0)
        #endif
    }

    private func stationaryTravel(panelWidth: CGFloat, containerWidth: CGFloat) -> CGFloat {
        max(1, min(panelWidth, containerWidth * 0.38))
    }

    private func stationaryDragOffset(
        translationX: CGFloat,
        origin: CGFloat,
        panelWidth: CGFloat,
        containerWidth: CGFloat
    ) -> CGFloat {
        let base: CGFloat = presented ? 1 : 0
        let travel = stationaryTravel(panelWidth: panelWidth, containerWidth: containerWidth)
        let position = origin + translationX / travel
        let overshoot = max(0, position - 1)
        let fraction = overshoot == 0 ? max(0, position) : 1 + overshoot / (3 + overshoot)
        return (fraction - base) * panelWidth
    }

    private func captureStationaryDragOrigin() {
        let shown = animatedFraction
        let stretch = min(0.95, max(0, shown - 1))
        dragOrigin = shown <= 1 ? shown : 1 + 3 * stretch / (1 - stretch)
    }

    private func updateDrag(translation: CGSize, panelWidth: CGFloat, containerWidth: CGFloat) {
        guard !rejectedGesture else { return }
        if !isGestureActive, abs(translation.height) >= 10,
           abs(translation.width) <= abs(translation.height) * 2 {
            rejectedGesture = true
            return
        }
        let gestureIsEligible = LUIDrawerGeometry.gestureIsEligible(
            enabled: presented || model.isEnabled,
            translationX: Double(translation.width),
            translationY: Double(translation.height)
        )
        if isGestureActive || gestureIsEligible {
            backend.setDrawerInteractionLocked(true, node: model.id)
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                if !isGestureActive {
                    // The new drag owns the lock; an interrupted transition must
                    // not release it through its completion or fallback timer.
                    transitionGeneration += 1
                    isAnimating = false
                }
                if !isGestureActive, stationaryOverlay {
                    captureStationaryDragOrigin()
                }
                isGestureActive = true
                dragOffset = stationaryOverlay
                    ? stationaryDragOffset(
                        translationX: translation.width,
                        origin: dragOrigin ?? (presented ? 1 : 0),
                        panelWidth: panelWidth,
                        containerWidth: containerWidth
                    )
                    : CGFloat(LUIDrawerGeometry.dragOffset(
                        isPresented: presented,
                        translation: Double(translation.width),
                        width: 0
                    ))
            }
        } else {
            dragOffset = 0
        }
    }

    private func finishDrag(
        translation: CGSize,
        predicted: CGSize,
        panelWidth: CGFloat,
        containerWidth: CGFloat
    ) {
        rejectedGesture = false
        guard isGestureActive else {
            dragOffset = 0
            return
        }
        if stationaryOverlay {
            let travel = stationaryTravel(panelWidth: panelWidth, containerWidth: containerWidth)
            let origin = dragOrigin ?? (presented ? 1 : 0)
            // UIKit supplies velocity through the same 0.2s prediction used by
            // LUIDrawerNativeInteraction; Reduo's drawer projects 0.15s.
            let velocity = (predicted.width - translation.width) / 0.2
            let projected = origin + (translation.width + velocity * 0.15) / travel
            let selected = projected >= (presented ? 0.65 : 0.35)
            let position = origin + translation.width / travel
            let stretch = 3 + max(0, position - 1)
            let speed = velocity / travel * (position > 1 ? 3 / (stretch * stretch) : 1)
            let currentFraction = (presented ? 1 : 0) + dragOffset / panelWidth
            let distance = (selected ? 1 : 0) - currentFraction
            let springVelocity = abs(distance) > 0.001
                ? min(10, max(-10, speed / distance))
                : 0
            dragOrigin = nil
            updatePresentation(selected, stationarySpringVelocity: springVelocity)
        } else {
            updatePresentation(LUIDrawerGeometry.targetIsPresented(
                isPresented: presented,
                translation: Double(translation.width),
                predictedTranslation: Double(predicted.width),
                width: Double(panelWidth)
            ))
        }
        isGestureActive = false
    }

    private func drawerGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { updateDrag(translation: $0.translation, panelWidth: width, containerWidth: width) }
            .onEnded {
                finishDrag(translation: $0.translation,
                    predicted: $0.predictedEndTranslation,
                    panelWidth: width, containerWidth: width)
            }
    }

    private func updatePresentation(_ selected: Bool, stationarySpringVelocity: CGFloat = 0) {
        guard presented || model.isEnabled else { return }
        if selected != model.isSelected,
           (try? backend.performToggle(node: model.id, checked: selected)) == nil {
            // The toggle was rejected (e.g. the node went disabled) — keep the
            // presented state in sync with the model instead of animating.
            return
        }
        animatePresentation(selected, stationarySpringVelocity: stationarySpringVelocity)
    }

    private func animatePresentation(_ selected: Bool, stationarySpringVelocity: CGFloat = 0) {
        transitionGeneration += 1
        let generation = transitionGeneration
        isAnimating = true
        backend.setDrawerInteractionLocked(true, node: model.id)
        #if DEBUG
        transitionStartedAt = ProcessInfo.processInfo.systemUptime
        print(
            "LUI_DRAWER transition=begin generation=\(generation) selected=\(selected)"
        )
        #endif
        let animation: Animation = stationaryOverlay
            ? (reduceMotion
                ? .easeOut(duration: 0.15)
                : .interpolatingSpring(
                    duration: 0.29,
                    bounce: 0,
                    initialVelocity: stationarySpringVelocity
                ))
            : .spring(response: 0.28, dampingFraction: 0.9)
        withAnimation(
            animation,
            completionCriteria: .logicallyComplete
        ) {
            presented = selected
            dragOffset = 0
        } completion: {
            finishAnimation(generation: generation, selected: selected)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(
                LUIDrawerInteractionPolicy.transitionLockMilliseconds
            ))
            finishAnimation(generation: generation, selected: selected)
        }
    }

    private func finishAnimation(generation: Int, selected: Bool) {
        guard isAnimating, !isGestureActive,
              transitionGeneration == generation,
              presented == selected else { return }
        isAnimating = false
        backend.setDrawerInteractionLocked(false, node: model.id)
        #if DEBUG
        let elapsedMilliseconds =
            (ProcessInfo.processInfo.systemUptime - transitionStartedAt) * 1_000
        print(
            String(
                format: "LUI_DRAWER transition=end generation=%d selected=%@ duration_ms=%.3f",
                generation,
                selected.description,
                elapsedMilliseconds
            )
        )
        #endif
    }
}

private struct LUIDrawerSafeAreaReaderModifier: ViewModifier {
    let update: (CGFloat, CGFloat) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        content.background(LUIDrawerWindowSafeAreaReader(update: update))
        #else
        content
        #endif
    }
}

#if os(iOS)
/// `ignoresSafeArea` intentionally makes GeometryReader's own insets zero, so
/// read the host window's insets directly when laying out the drawer's panels.
private struct LUIDrawerWindowSafeAreaReader: UIViewRepresentable {
    let update: (CGFloat, CGFloat) -> Void

    func makeUIView(context: Context) -> Probe { Probe(update: update) }

    func updateUIView(_ view: Probe, context: Context) {
        view.update = update
        view.report()
    }

    final class Probe: UIView {
        var update: (CGFloat, CGFloat) -> Void
        private var reportedTop: CGFloat?
        private var reportedBottom: CGFloat?

        init(update: @escaping (CGFloat, CGFloat) -> Void) {
            self.update = update
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }

        func report() {
            guard let window else { return }
            let top = window.safeAreaInsets.top
            let bottom = window.safeAreaInsets.bottom
            guard reportedTop != top || reportedBottom != bottom else { return }
            reportedTop = top
            reportedBottom = bottom
            DispatchQueue.main.async { [update] in update(top, bottom) }
        }
    }
}
#endif

private struct LUIDrawerFullScreenModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        content.ignoresSafeArea(.container)
    }
}

private struct LUIDrawerInteractionShieldModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .ignoresSafeArea(.container)
            .zIndex(1_000)
    }
}

private struct LUIDrawerMainSafeAreaModifier: ViewModifier {
    let top: CGFloat
    let bottom: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        content.padding(.top, top)
            .padding(.bottom, bottom)
    }
}

private struct LUIDrawerMainSurfaceModifier: ViewModifier {
    let stationaryOverlay: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if stationaryOverlay {
            content
        } else {
            content.background(.ultraThinMaterial)
        }
    }
}

#if os(iOS)
// Runtime availability alone cannot hide these APIs from pre-iOS 27.1 SDKs.
#if !targetEnvironment(macCatalyst) && canImport(SwiftUI, _version: 8.1)
@available(iOS 27.1, *)
private struct LUIDrawerVerticalBarSceneReader: UIViewRepresentable {
    let update: (Bool) -> Void

    func makeUIView(context: Context) -> Probe { Probe(update: update) }
    func updateUIView(_ view: Probe, context: Context) {
        view.update = update
        view.observeWindow()
    }

    final class Probe: UIView {
        var update: (Bool) -> Void
        private weak var observedWindow: UIWindow?
        private var registration: UITraitChangeRegistration?
        private var reported: Bool?

        init(update: @escaping (Bool) -> Void) {
            self.update = update
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            observeWindow()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        func observeWindow() {
            if observedWindow !== window {
                if let registration { observedWindow?.unregisterForTraitChanges(registration) }
                observedWindow = window
                registration = window?.registerForTraitChanges(
                    UITraitCollection.systemTraitsAffectingVerticalBarEdge
                ) { [weak self] (_: UIWindow, _: UITraitCollection) in
                    self?.report()
                }
            }
            report()
        }

        private func report() {
            guard let window else { return }
            // Use the window's preference, independent of bars in the moving panel.
            let value = window.traitCollection.verticalBarEdge != .unspecified
            guard reported != value else { return }
            reported = value
            DispatchQueue.main.async { [weak self] in self?.update(value) }
        }
    }
}
#endif

/// Arbitrate drawer pans before descendant scroll views begin, without changing
/// SwiftUI's scroll environment and reevaluating every mounted row.
private struct LUIDrawerNativeInteraction: UIViewRepresentable {
    let isEnabled: Bool
    let isPresented: Bool
    let isLocked: Bool
    let rejectsNestedNavigation: Bool
    let onChanged: (CGSize) -> Void
    let onEnded: (CGSize, CGSize) -> Void
    let onCancelled: () -> Void

    func makeUIView(context: Context) -> DrawerInteractionView {
        DrawerInteractionView(configuration: self)
    }

    func updateUIView(_ view: DrawerInteractionView, context: Context) {
        view.configuration = self
        view.updateInteraction()
        // Descendant ScrollViews commit their UIKit configuration in this update.
        DispatchQueue.main.async { [weak view] in view?.updateInteraction() }
    }

    static func dismantleUIView(_ view: DrawerInteractionView, coordinator: ()) {
        view.detach()
    }

    final class DrawerInteractionView: UIView, UIGestureRecognizerDelegate {
        var configuration: LUIDrawerNativeInteraction
        private weak var gestureRoot: UIView?
        private var registeredScrollViews = NSHashTable<UIScrollView>.weakObjects()
        private struct ScrollState {
            let scroll: UIScrollView
            let enabled: Bool
            let verticalIndicator: Bool
            let horizontalIndicator: Bool
            let offset: CGPoint
        }
        private var suspended: [ObjectIdentifier: ScrollState] = [:]
        private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))

        init(configuration: LUIDrawerNativeInteraction) {
            self.configuration = configuration
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            pan.delegate = self
            pan.name = "lui.drawer"
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { updateInteraction() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateInteraction()
        }

        func updateInteraction() {
            guard window != nil else { return }
            if gestureRoot == nil {
                var responder: UIResponder? = self
                while let current = responder {
                    if let controller = current as? UIViewController {
                        gestureRoot = controller.view
                        controller.view.addGestureRecognizer(pan)
                        break
                    }
                    responder = current.next
                }
            }
            guard let root = gestureRoot else { return }
            let dragging = pan.state == .began || pan.state == .changed
            let locked = configuration.isLocked || dragging
            var pending = [root]
            while let view = pending.popLast() {
                pending.append(contentsOf: view.subviews)
                guard let scroll = view as? UIScrollView else { continue }
                if !registeredScrollViews.contains(scroll) {
                    scroll.panGestureRecognizer.require(toFail: pan)
                    registeredScrollViews.add(scroll)
                }
                if locked {
                    let id = ObjectIdentifier(scroll)
                    let state = suspended[id] ?? ScrollState(scroll: scroll,
                        enabled: scroll.isScrollEnabled,
                        verticalIndicator: scroll.showsVerticalScrollIndicator,
                        horizontalIndicator: scroll.showsHorizontalScrollIndicator,
                        offset: scroll.contentOffset)
                    suspended[id] = state
                    scroll.setContentOffset(state.offset, animated: false)
                    scroll.showsVerticalScrollIndicator = false
                    scroll.showsHorizontalScrollIndicator = false
                    scroll.isScrollEnabled = false
                    scroll.contentOffset = state.offset
                }
            }
            if !locked { restoreScrolling() }
        }

        private func restoreScrolling() {
            for state in suspended.values {
                state.scroll.isScrollEnabled = state.enabled
                state.scroll.showsVerticalScrollIndicator = state.verticalIndicator
                state.scroll.showsHorizontalScrollIndicator = state.horizontalIndicator
                state.scroll.contentOffset = state.offset
            }
            suspended.removeAll()
        }

        func detach() {
            restoreScrolling()
            gestureRoot?.removeGestureRecognizer(pan)
            gestureRoot = nil
            registeredScrollViews.removeAllObjects()
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard configuration.isEnabled,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            if let root = gestureRoot {
                let location = pan.location(in: root)
                let translation = pan.translation(in: root)
                let origin = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
                if configuration.rejectsNestedNavigation,
                   root.hitTest(origin, with: nil).map(hasNestedNavigationAncestor) == true {
                    return false
                }
                if (configuration.rejectsNestedNavigation || !configuration.isPresented),
                   LUIDrawerScrollInteractionPolicy.defersToHorizontalScroll(from: root.hitTest(origin, with: nil)) {
                    return false
                }
            }
            let velocity = pan.velocity(in: gestureRoot)
            guard abs(velocity.x) > abs(velocity.y) * 2 else { return false }
            if configuration.rejectsNestedNavigation, configuration.isPresented {
                return true
            }
            return configuration.isPresented ? velocity.x < 0 : velocity.x > 0
        }


        private func hasNestedNavigationAncestor(_ hit: UIView) -> Bool {
            var responder: UIResponder? = hit
            while let current = responder {
                if let controller = current as? UIViewController,
                   let navigation = (controller as? UINavigationController) ?? controller.navigationController,
                   navigation.viewControllers.count > 1 {
                    return true
                }
                responder = current.next
            }
            return false
        }

        @objc private func dragged(_ pan: UIPanGestureRecognizer) {
            let translation = pan.translation(in: gestureRoot)
            let size = CGSize(width: translation.x, height: translation.y)
            switch pan.state {
            case .began, .changed:
                updateInteraction()
                configuration.onChanged(size)
            case .ended:
                let velocity = pan.velocity(in: gestureRoot)
                configuration.onEnded(size, CGSize(width: translation.x + velocity.x * 0.2,
                    height: translation.y + velocity.y * 0.2))
                updateInteraction()
            case .cancelled, .failed:
                configuration.onCancelled()
                updateInteraction()
            default: break
            }
        }
    }
}
#endif
