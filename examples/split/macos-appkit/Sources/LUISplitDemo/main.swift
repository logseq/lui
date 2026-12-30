#if canImport(AppKit)
import AppKit
import Darwin
import Foundation
import LUIAppleBackend
import SwiftUI

private typealias PatchCallback = @convention(c) (UnsafePointer<CChar>?) -> Void
private typealias StartFunction = @convention(c) (PatchCallback?, Int32, Int32) -> Int32
private typealias VirtualRowsVersionFunction = @convention(c) () -> Int32
private typealias VirtualWindowFunction = @convention(c) (Int64, Int64, Int64, Int64, UnsafePointer<Int64>?, Int32) -> Int32
private typealias VirtualRetentionFunction = @convention(c) (Int64, Int64, UnsafePointer<CChar>?, Int32) -> Int32
private typealias VisibleRangeFunction = @convention(c) (Int64, Int64, Int64) -> Int32
private typealias ScrollCompletedFunction = @convention(c) (Int64, Int64, UnsafePointer<CChar>?) -> Int32
private typealias StopFunction = @convention(c) () -> Int32
private typealias AppearFunction = @convention(c) (Int64) -> Int32
private typealias PressFunction = @convention(c) (Int64) -> Int32
private typealias LongPressFunction = @convention(c) (Int64) -> Int32
private typealias TextChangedFunction =
    @convention(c) (Int64, UnsafePointer<CChar>?, Int32) -> Int32
private typealias SubmitFunction = @convention(c) (Int64) -> Int32
private typealias DismissFunction = @convention(c) (Int64) -> Int32
private typealias PickedFunction =
    @convention(c) (Int64, UnsafePointer<CChar>?, Int32) -> Int32
private typealias DoublePressFunction = @convention(c) (Int64) -> Int32
private typealias ToggleChangedFunction = @convention(c) (Int64, Int32) -> Int32
private typealias RadioChangedFunction = @convention(c) (Int64) -> Int32
private typealias SliderChangedFunction = @convention(c) (Int64, Double) -> Int32
private typealias PointerDetailFunction =
    @convention(c) (
        Int64, Double, Double, Int32, Int32, UnsafePointer<CChar>?
    ) -> Int32
private typealias ExtensionEventFunction =
    @convention(c) (
        Int64, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?
    ) -> Int32

nonisolated(unsafe) private var activeHost: SplitDemoHost?

nonisolated(unsafe) private let receivePatch: PatchCallback = { source in
    guard let source else { return }
    let json = String(cString: source)
    MainActor.assumeIsolated {
        activeHost?.apply(json: json)
    }
}

// Host-side flat encoding matching Lui_json.parse_values on the OCaml side.
private func luiExtensionValuesJSON(_ values: [String: LUIExtensionValue]) -> String {
    func escape(_ string: String) -> String {
        var result = ""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.value < 0x20 {
                    result += String(format: "\\u%04x", scalar.value)
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }
    let fields = values
        .sorted { $0.key < $1.key }
        .map { name, value -> String in
            switch value {
            case let .string(text):
                return "\"\(escape(name))\":\"\(escape(text))\""
            case let .bool(flag):
                return "\"\(escape(name))\":\(flag ? "true" : "false")"
            case let .int(number):
                return "\"\(escape(name))\":\(number)"
            case let .double(number):
                return "\"\(escape(name))\":\(number)"
            }
        }
    return "{\(fields.joined(separator: ","))}"
}

@MainActor
private final class NativeSplitRuntime {
    private let handle: UnsafeMutableRawPointer
    let clock: LUIRuntimeClock
    private let nativeHostCode: Int32
    private let virtualWindowFunction: VirtualWindowFunction?
    private let virtualRetentionFunction: VirtualRetentionFunction?
    private let visibleRangeFunction: VisibleRangeFunction?
    private let scrollCompletedFunction: ScrollCompletedFunction?
    private let startFunction: StartFunction
    private let stopFunction: StopFunction
    private let environmentFunction: @convention(c) (Int64, Double, Int32) -> Int32
    private let frameFunction: @convention(c) (Int64, Double, Double, Double, Double) -> Int32
    private let appearFunction: AppearFunction
    private let pressFunction: PressFunction
    private let longPressFunction: LongPressFunction
    private let textChangedFunction: TextChangedFunction
    private let submitFunction: SubmitFunction
    private let dismissFunction: DismissFunction
    private let pickedFunction: PickedFunction
    private let doublePressFunction: DoublePressFunction
    private let toggleChangedFunction: ToggleChangedFunction
    private let radioChangedFunction: RadioChangedFunction
    private let sliderChangedFunction: SliderChangedFunction
    private let pressDetailFunction: PointerDetailFunction
    private let pointerDownFunction: PointerDetailFunction
    private let pointerUpFunction: PointerDetailFunction
    private let pointerEnterFunction: AppearFunction
    private let pointerLeaveFunction: AppearFunction
    private let contextMenuPressFunction: PointerDetailFunction
    private let extensionEventFunction: ExtensionEventFunction
    let recovery: LUINativeRefusalRecovery
    let agent: LUINativeAgent

    init(path: String) throws {
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            throw RuntimeError(String(cString: dlerror()))
        }
        self.handle = handle
        clock = LUIRuntimeClock(library: handle)
        let version = dlsym(handle, "lui_ocaml_virtual_rows_version").map {
            unsafeBitCast($0, to: VirtualRowsVersionFunction.self)()
        } ?? 0
        virtualWindowFunction = dlsym(handle, "lui_ocaml_virtual_window").map {
            unsafeBitCast($0, to: VirtualWindowFunction.self)
        }
        nativeHostCode = version == 1 && virtualWindowFunction != nil ? 258 : 2
        virtualRetentionFunction = try? Self.load("lui_ocaml_virtual_retention_utf8", from: handle)
        visibleRangeFunction = dlsym(handle, "lui_ocaml_visible_range").map {
            unsafeBitCast($0, to: VisibleRangeFunction.self)
        }
        scrollCompletedFunction = dlsym(handle, "lui_ocaml_scroll_completed").map {
            unsafeBitCast($0, to: ScrollCompletedFunction.self)
        }
        startFunction = try Self.load("lui_ocaml_start", from: handle)
        stopFunction = try Self.load("lui_ocaml_stop", from: handle)
        environmentFunction = try Self.load("lui_ocaml_environment_changed", from: handle)
        frameFunction = try Self.load("lui_ocaml_frame_changed", from: handle)
        appearFunction = try Self.load("lui_ocaml_appear", from: handle)
        pressFunction = try Self.load("lui_ocaml_press", from: handle)
        longPressFunction = try Self.load("lui_ocaml_long_press", from: handle)
        textChangedFunction = try Self.load("lui_ocaml_text_changed_utf8", from: handle)
        submitFunction = try Self.load("lui_ocaml_submit", from: handle)
        dismissFunction = try Self.load("lui_ocaml_dismiss", from: handle)
        pickedFunction = try Self.load("lui_ocaml_picked_utf8", from: handle)
        doublePressFunction = try Self.load("lui_ocaml_double_press", from: handle)
        toggleChangedFunction = try Self.load("lui_ocaml_toggle_changed", from: handle)
        radioChangedFunction = try Self.load("lui_ocaml_radio_changed", from: handle)
        sliderChangedFunction = try Self.load("lui_ocaml_slider_changed", from: handle)
        pressDetailFunction = try Self.load("lui_ocaml_press_detail", from: handle)
        pointerDownFunction = try Self.load("lui_ocaml_pointer_down", from: handle)
        pointerUpFunction = try Self.load("lui_ocaml_pointer_up", from: handle)
        pointerEnterFunction = try Self.load("lui_ocaml_pointer_enter", from: handle)
        pointerLeaveFunction = try Self.load("lui_ocaml_pointer_leave", from: handle)
        contextMenuPressFunction = try Self.load("lui_ocaml_context_menu_press", from: handle)
        extensionEventFunction = try Self.load("lui_ocaml_extension_event", from: handle)
        recovery = LUINativeRefusalRecovery(library: handle)
        agent = LUINativeAgent(library: handle, recovery: recovery)
        clock.recovery = recovery
    }

    func start() throws {
        guard startFunction(receivePatch, 1, nativeHostCode) == 1 else {
            let reason = recovery.takeFailure().map { ": \($0)" } ?? ""
            throw RuntimeError("LUI Split initialization failed\(reason)")
        }
        clock.reschedule()
    }

    func stop() {
        clock.cancel()
        _ = stopFunction()
    }

    func virtualWindow(node: Int, generation: Int, first: Int, last: Int, pins: [Int]) {
        let ids = pins.map(Int64.init)
        ids.withUnsafeBufferPointer {
            recovery.check(virtualWindowFunction?(Int64(node), Int64(generation), Int64(first), Int64(last), $0.baseAddress, Int32($0.count)))
        }
    }

    func virtualRetention(owner: Int, ticket: Int, receipt: String) {
        guard let length = Int32(exactly: receipt.utf8.count) else { recovery.check(0); return }
        receipt.withCString {
            recovery.check(virtualRetentionFunction?(Int64(owner), Int64(ticket), $0, length))
        }
    }

    func visibleRange(node: Int, first: Int, last: Int) {
        recovery.check(visibleRangeFunction?(Int64(node), Int64(first), Int64(last)))
    }

    func scrollCompleted(node: Int, token: Int, outcome: String) {
        outcome.withCString { recovery.check(scrollCompletedFunction?(Int64(node), Int64(token), $0)) }
    }

    func environment(node: Int, width: Double, dark: Bool) {
        recovery.check(environmentFunction(Int64(node), width, dark ? 1 : 0))
    }
    func frame(node: Int, x: Double, y: Double, width: Double, height: Double) {
        recovery.check(frameFunction(Int64(node), x, y, width, height))
    }
    func appear(node: Int) { recovery.check(appearFunction(Int64(node))) }

    func press(node: Int) { recovery.check(pressFunction(Int64(node))) }

    func longPress(node: Int) { recovery.check(longPressFunction(Int64(node))) }

    func textChanged(node: Int, text: String) {
        text.withCString { source in
            recovery.check(textChangedFunction(Int64(node), source, Int32(text.utf8.count)))
        }
    }

    func submit(node: Int) { recovery.check(submitFunction(Int64(node))) }

    func dismiss(node: Int) { recovery.check(dismissFunction(Int64(node))) }

    func picked(node: Int, payload: String) {
        payload.withCString { source in
            recovery.check(pickedFunction(Int64(node), source, Int32(payload.utf8.count)))
        }
    }

    func doublePress(node: Int) { recovery.check(doublePressFunction(Int64(node))) }

    func toggleChanged(node: Int, checked: Bool) {
        recovery.check(toggleChangedFunction(Int64(node), checked ? 1 : 0))
    }

    func radioChanged(node: Int) { recovery.check(radioChangedFunction(Int64(node))) }

    func sliderChanged(node: Int, value: Double) {
        recovery.check(sliderChangedFunction(Int64(node), value))
    }

    func pointerDetail(
        _ function: PointerDetailFunction, node: Int,
        x: Double, y: Double, modifiers: Int, button: Int, targetClass: String
    ) {
        targetClass.withCString { source in
            recovery.check(function(
                Int64(node), x, y, Int32(modifiers), Int32(button), source))
        }
    }

    func pressDetail(node: Int, x: Double, y: Double, modifiers: Int, button: Int, targetClass: String) {
        pointerDetail(pressDetailFunction, node: node, x: x, y: y,
                      modifiers: modifiers, button: button, targetClass: targetClass)
    }

    func pointerDown(node: Int, x: Double, y: Double, modifiers: Int, button: Int, targetClass: String) {
        pointerDetail(pointerDownFunction, node: node, x: x, y: y,
                      modifiers: modifiers, button: button, targetClass: targetClass)
    }

    func pointerUp(node: Int, x: Double, y: Double, modifiers: Int, button: Int, targetClass: String) {
        pointerDetail(pointerUpFunction, node: node, x: x, y: y,
                      modifiers: modifiers, button: button, targetClass: targetClass)
    }

    func pointerEnter(node: Int) { recovery.check(pointerEnterFunction(Int64(node))) }

    func pointerLeave(node: Int) { recovery.check(pointerLeaveFunction(Int64(node))) }

    func contextMenuPress(node: Int, x: Double, y: Double, modifiers: Int, button: Int, targetClass: String) {
        pointerDetail(contextMenuPressFunction, node: node, x: x, y: y,
                      modifiers: modifiers, button: button, targetClass: targetClass)
    }

    func extensionEvent(
        node: Int, identifier: String, name: String,
        values: [String: LUIExtensionValue]
    ) {
        let json = luiExtensionValuesJSON(values)
        identifier.withCString { identifierSource in
            name.withCString { nameSource in
                json.withCString { jsonSource in
                    recovery.check(extensionEventFunction(
                        Int64(node), identifierSource, nameSource, jsonSource))
                }
            }
        }
    }

    private static func load<Function>(
        _ name: String,
        from handle: UnsafeMutableRawPointer
    ) throws -> Function {
        guard let symbol = dlsym(handle, name) else {
            throw RuntimeError("Missing native symbol: \(name)")
        }
        return unsafeBitCast(symbol, to: Function.self)
    }
}

private struct RuntimeError: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

@MainActor
private func splitExtensionRegistry() -> LUIAppleExtensionRegistry {
    let registry = LUIAppleExtensionRegistry()
    do {
        try LUISplit.register(in: registry)
    } catch {
        assertionFailure("split extension registry failed: \(error)")
    }
    return registry
}

@MainActor
private final class SplitDemoHost: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let backend: LUIAppleBackend
    private let content = NSView()
    private var runtime: NativeSplitRuntime?
    #if DEBUG
    private var agentServer: LUIAgentServer?
    #endif
    private var window: NSWindow?
    private var hostedRootID: Int?

    override init() {
        do {
            backend = try LUIAppleBackend(
                extensionRegistry: splitExtensionRegistry())
        } catch {
            assertionFailure("split backend failed: \(error)")
            backend = LUIAppleBackend()
        }
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let path = try libraryPath()
            let runtime = try NativeSplitRuntime(path: path)
            self.runtime = runtime
            activeHost = self
            backend.onEvent = { [weak self] event in
                defer { self?.runtime?.clock.reschedule() }
                switch event {
                case let .environmentChanged(node, width, dark):
                    self?.runtime?.environment(node: node, width: width, dark: dark)
                case let .frameChanged(node, x, y, width, height):
                    self?.runtime?.frame(node: node, x: x, y: y, width: width, height: height)
                case .selectionChanged, .scrollEdges, .scrollPhase, .focusWithinChanged:
                    break
                case let .appear(node):
                    self?.runtime?.appear(node: node)
                case let .press(node):
                    self?.runtime?.press(node: node)
                case let .longPress(node):
                    self?.runtime?.longPress(node: node)
                case let .textChanged(node, text):
                    self?.runtime?.textChanged(node: node, text: text)
                case let .submit(node):
                    self?.runtime?.submit(node: node)
                case let .toggleChanged(node, checked):
                    self?.runtime?.toggleChanged(node: node, checked: checked)
                case let .change(node):
                    self?.runtime?.radioChanged(node: node)
                case let .valueChanged(node, value):
                    self?.runtime?.sliderChanged(node: node, value: value)
                case let .dismiss(node):
                    self?.runtime?.dismiss(node: node)
                case let .picked(node, payload):
                    self?.runtime?.picked(node: node, payload: payload)
                case let .doublePress(node):
                    self?.runtime?.doublePress(node: node)
                case let .pressDetail(node, x, y, modifiers, button, targetClass):
                    self?.runtime?.pressDetail(
                        node: node, x: x, y: y, modifiers: modifiers,
                        button: button, targetClass: targetClass)
                case let .pointerDown(node, x, y, modifiers, button, targetClass):
                    self?.runtime?.pointerDown(
                        node: node, x: x, y: y, modifiers: modifiers,
                        button: button, targetClass: targetClass)
                case let .pointerUp(node, x, y, modifiers, button, targetClass):
                    self?.runtime?.pointerUp(
                        node: node, x: x, y: y, modifiers: modifiers,
                        button: button, targetClass: targetClass)
                case let .pointerEnter(node):
                    self?.runtime?.pointerEnter(node: node)
                case let .pointerLeave(node):
                    self?.runtime?.pointerLeave(node: node)
                case let .contextMenuPress(node, x, y, modifiers, button, targetClass):
                    self?.runtime?.contextMenuPress(
                        node: node, x: x, y: y, modifiers: modifiers,
                        button: button, targetClass: targetClass)
                case let .`extension`(node, identifier, name, values):
                    self?.runtime?.extensionEvent(
                        node: node, identifier: identifier, name: name,
                        values: values)
                case let .virtualWindow(node, generation, first, last, pins):
                    self?.runtime?.virtualWindow(node: node, generation: generation, first: first, last: last, pins: pins)
                case let .virtualRetention(owner, ticket, receipt):
                    self?.runtime?.virtualRetention(owner: owner, ticket: ticket, receipt: receipt)
                case let .scrollCompleted(node, token, outcome):
                    self?.runtime?.scrollCompleted(node: node, token: token, outcome: outcome)
                case let .visibleRange(node, first, last):
                    self?.runtime?.visibleRange(node: node, first: first, last: last)
                }
            }
            makeWindow()
            try runtime.start()
            #if DEBUG
            agentServer = try LUIAgentServer.startFromEnvironment { request in
                defer { runtime.clock.reschedule() }
                return runtime.agent.answer(request)
            }
            #endif
            window?.makeKeyAndOrderFront(nil)
            if #available(macOS 14.0, *) {
                NSApplication.shared.activate()
            } else {
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
        } catch {
            present(error: error)
            NSApplication.shared.terminate(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        #if DEBUG
        agentServer?.stop()
        agentServer = nil
        #endif
        runtime?.stop()
        runtime = nil
        activeHost = nil
    }

    func apply(json: String) {
        do {
            if runtime?.recovery.isReceivingSnapshot == true {
                try backend.applySnapshot(json: json)
            } else {
                try backend.apply(json: json)
            }
            refreshRoot()
        } catch {
            present(error: error)
        }
    }

    private func makeWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "LUI · Split"
        window.center()
        window.contentView = content
        window.delegate = self
        self.window = window
    }

    private func refreshRoot() {
        guard let rootID = backend.rootIDs.first else {
            content.subviews.forEach { $0.removeFromSuperview() }
            hostedRootID = nil
            return
        }
        guard hostedRootID != rootID else { return }
        content.subviews.forEach { $0.removeFromSuperview() }
        let root = NSHostingView(
            rootView: LUISwiftUIRoot(backend: backend, rootID: rootID)
                .padding(8)
        )
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        hostedRootID = rootID
    }

    private func libraryPath() throws -> String {
        if let path = ProcessInfo.processInfo.environment["LUI_SPLIT_LIBRARY"],
           !path.isEmpty {
            return path
        }
        let executable = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0])
        return executable
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Frameworks/liblui_split.dylib")
            .path
    }

    private func present(error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "LUI Split could not start"
        alert.informativeText = String(describing: error)
        alert.runModal()
    }
}

private let application = NSApplication.shared
private let delegate = SplitDemoHost()
application.setActivationPolicy(.regular)
application.delegate = delegate
application.run()
#endif
