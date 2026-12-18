import Foundation
import Observation
import SwiftUI

public enum LUIExtensionValue: Equatable, Sendable {
    case string(String)
    case bool(Bool)
    case int(Int)
    case double(Double)
}

public enum LUIExtensionValueKind: Sendable {
    case string
    case bool
    case int
    case double

    func accepts(_ value: LUIWireValue) -> Bool {
        switch self {
        case .string:
            if case .string = value { return true }
        case .bool:
            if case .bool = value { return true }
        case .int:
            if case .int = value { return true }
        case .double:
            switch value {
            case .double(let number): return number.isFinite
            case .int: return true
            default: break
            }
        }
        return false
    }

    func normalize(_ value: LUIWireValue) -> LUIWireValue {
        switch self {
        case .double:
            if case .int(let number) = value {
                return .double(Double(number))
            }
        default:
            break
        }
        return value
    }
}

public struct LUIExtensionProperty: Sendable {
    public let name: String
    public let kind: LUIExtensionValueKind
    public let isRequired: Bool
    public let defaultValue: LUIExtensionValue?

    public init(
        name: String,
        kind: LUIExtensionValueKind,
        isRequired: Bool = false,
        defaultValue: LUIExtensionValue? = nil
    ) {
        self.name = name
        self.kind = kind
        self.isRequired = isRequired
        self.defaultValue = defaultValue
    }
}

public struct LUIExtensionEventField: Sendable {
    public let name: String
    public let kind: LUIExtensionValueKind
    public let isRequired: Bool

    public init(name: String, kind: LUIExtensionValueKind, isRequired: Bool = false) {
        self.name = name
        self.kind = kind
        self.isRequired = isRequired
    }
}

public struct LUIExtensionEvent: Sendable {
    public let name: String
    public let fields: [LUIExtensionEventField]

    public init(name: String, fields: [LUIExtensionEventField] = []) {
        self.name = name
        self.fields = fields
    }
}

@MainActor
public struct LUIAppleExtension {
    public typealias ViewFactory = @MainActor (LUIAppleExtensionViewContext) -> AnyView

    public let identifier: String
    public let fingerprint: String
    public let acceptsStandardChildren: Bool
    public let childIdentifiers: [String]
    public let properties: [LUIExtensionProperty]
    public let events: [LUIExtensionEvent]
    /// Whether the extension's rendered content can receive user interaction.
    /// Noninteractive extensions default to true to preserve conservative
    /// row-hit-testing behavior for existing registrations.
    public let isInteractive: Bool
    let isTweak: Bool
    let viewFactory: ViewFactory

    public init(
        identifier: String,
        fingerprint: String,
        acceptsStandardChildren: Bool = false,
        childIdentifiers: [String] = [],
        properties: [LUIExtensionProperty] = [],
        events: [LUIExtensionEvent] = [],
        isInteractive: Bool = true,
        viewFactory: @escaping ViewFactory
    ) {
        self.identifier = identifier
        self.fingerprint = fingerprint
        self.acceptsStandardChildren = acceptsStandardChildren
        self.childIdentifiers = childIdentifiers
        self.properties = properties
        self.events = events
        self.isInteractive = isInteractive
        isTweak = false
        self.viewFactory = viewFactory
    }

    init(
        identifier: String,
        fingerprint: String,
        properties: [LUIExtensionProperty],
        isTweak: Bool,
        viewFactory: @escaping ViewFactory
    ) {
        self.identifier = identifier
        self.fingerprint = fingerprint
        acceptsStandardChildren = true
        childIdentifiers = []
        self.properties = properties
        events = []
        isInteractive = true
        self.isTweak = isTweak
        self.viewFactory = viewFactory
    }
}

@MainActor
public struct LUIAppleTweak {
    public typealias Modifier = @MainActor (AnyView, LUIAppleExtensionViewContext) -> AnyView

    public let identifier: String
    public let fingerprint: String
    public let properties: [LUIExtensionProperty]
    let modifier: Modifier

    public init(
        identifier: String,
        fingerprint: String,
        properties: [LUIExtensionProperty] = [],
        modifier: @escaping Modifier
    ) {
        self.identifier = identifier
        self.fingerprint = fingerprint
        self.properties = properties
        self.modifier = modifier
    }
}

@MainActor
public final class LUIAppleExtensionRegistry {
    private(set) var registrations: [String: LUIAppleExtension] = [:]
    private var isFrozen = false

    public init() {}

    public func register(_ registration: LUIAppleExtension) throws {
        guard !isFrozen else { throw invalid("extension registry is frozen") }
        guard Self.isValidName(registration.identifier) else {
            throw invalid("invalid extension identifier")
        }
        guard LUINodeKind(rawValue: registration.identifier) == nil else {
            throw invalid("extension identifier shadows a standard node")
        }
        guard registrations[registration.identifier] == nil else {
            throw invalid("extension identifier is already registered")
        }
        guard registration.childIdentifiers.allSatisfy({ Self.isValidName($0) }) else {
            throw invalid("invalid extension child identifier")
        }
        try Self.validateUniqueNames(
            registration.childIdentifiers,
            label: "child identifier"
        )
        try Self.validateUniqueNames(registration.properties.map({ $0.name }), label: "property")
        try Self.validateUniqueNames(registration.events.map({ $0.name }), label: "event")
        for property in registration.properties {
            guard Self.isValidName(property.name) else {
                throw invalid("invalid extension property name")
            }
            if let value = property.defaultValue {
                guard property.kind.accepts(value.wireValue) else {
                    throw invalid("invalid extension property default")
                }
            }
        }
        for event in registration.events {
            guard Self.isValidName(event.name) else {
                throw invalid("invalid extension event name")
            }
            try Self.validateUniqueNames(event.fields.map({ $0.name }), label: "event field")
            guard event.fields.allSatisfy({ Self.isValidName($0.name) }) else {
                throw invalid("invalid extension event field name")
            }
        }
        registrations[registration.identifier] = registration
    }

    public func registerTweak(_ tweak: LUIAppleTweak) throws {
        let registration = LUIAppleExtension(
            identifier: tweak.identifier,
            fingerprint: tweak.fingerprint,
            properties: tweak.properties,
            isTweak: true
        ) { context in
            tweak.modifier(context.content, context)
        }
        try register(registration)
    }

    static func frozenEmpty() -> LUIAppleExtensionRegistry {
        let registry = LUIAppleExtensionRegistry()
        registry.isFrozen = true
        return registry
    }

    func freeze() throws {
        guard !isFrozen else { return }
        for registration in registrations.values {
            for child in registration.childIdentifiers where registrations[child] == nil {
                throw invalid("unknown extension child schema")
            }
        }
        isFrozen = true
    }

    func registration(_ identifier: String) -> LUIAppleExtension? {
        registrations[identifier]
    }

    private static func validateUniqueNames(_ names: [String], label: String) throws {
        guard Set(names).count == names.count else {
            throw LUIBackendError.invalidBatch("duplicate extension \(label)")
        }
    }

    private static func isValidName(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        return value.split(separator: "-", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0.utf8.allSatisfy { byte in
                let value = Int(byte)
                return (value >= 97 && value <= 122) ||
                    (value >= 48 && value <= 57) ||
                    value == 95
            }
        }
    }

    private func invalid(_ message: String) -> LUIBackendError {
        .invalidBatch(message)
    }
}

@MainActor
public struct LUIAppleExtensionViewContext {
    public let nodeID: Int
    let backend: LUIAppleBackend
    private weak var eventOwner: LUIExtensionNodeModel?

    init(nodeID: Int, backend: LUIAppleBackend, eventOwner: LUIExtensionNodeModel?) {
        self.nodeID = nodeID
        self.backend = backend
        self.eventOwner = eventOwner
    }

    /// Check at action delivery time, including actions that began before a drawer drag.
    /// This does not suppress state updates sent through `emit`.
    public var isUserInteractionEnabled: Bool {
        backend.allowsControlInteraction(node: nodeID)
    }

    public func property(_ name: String) -> LUIExtensionValue? {
        backend.extensionModel(id: nodeID)?.property(name)
    }

    public var childIDs: [Int] {
        backend.extensionModel(id: nodeID)?.children ?? []
    }

    /// Tracked model revision — a view that reads this in its body
    /// subscribes to the node's mutations directly. Extension views read
    /// `childIDs`/`property(...)` which are plain backend lookups SwiftUI
    /// can't observe, so they must opt in to tracking via this read or
    /// they go stale whenever the delivering re-render is skipped.
    public var revision: Int {
        backend.extensionModel(id: nodeID)?.revision
            ?? backend.model(id: nodeID)?.revision
            ?? -1
    }

    public var content: AnyView {
        guard childIDs.count == 1 else { return AnyView(EmptyView()) }
        return content(for: childIDs[0])
    }

    public func content(for childID: Int) -> AnyView {
        guard childIDs.contains(childID) else { return AnyView(EmptyView()) }
        return backend.anyNodeView(nodeID: childID)
    }

    public func contentRevision(for childID: Int) -> Int? {
        guard childIDs.contains(childID) else { return nil }
        return backend.model(id: childID)?.revision
            ?? backend.extensionModel(id: childID)?.revision
    }

    public func childProperty(node childID: Int, _ name: String) -> LUIExtensionValue? {
        backend.extensionModel(id: childID)?.property(name)
    }

    /// Parent node id of any node in the tree — lets extension views walk
    /// ancestors (e.g. to build DOM-style event target snapshots).
    public func parentID(of nodeID: Int) -> Int? {
        backend.extensionModel(id: nodeID)?.parent
            ?? backend.model(id: nodeID)?.parent
    }

    /// The extension identifier ("logseq-div") of any extension node, or nil
    /// for standard (non-extension) nodes.
    public func extensionIdentifier(of nodeID: Int) -> String? {
        backend.extensionModel(id: nodeID)?.identifier
    }

    /// Deliver an event while the extension that created the context is retained.
    public func emit(name: String, values: [String: LUIExtensionValue] = [:]) throws {
        try emit(on: nodeID, name: name, values: values)
    }

    /// Children of any node in the tree — lets composite native views walk
    /// a subtree that is not their direct child list (e.g. a sidebar model
    /// extracted from a hidden DOM section).
    public func childIDs(of nodeID: Int) -> [Int] {
        backend.extensionModel(id: nodeID)?.children
            ?? backend.model(id: nodeID)?.children
            ?? []
    }

    /// Emit an event as if it came from another node in the tree — lets a
    /// composite native component (e.g. a native sidebar replacing hidden
    /// DOM rows) fire a descendant's handlers.
    public func emit(on nodeID: Int, name: String, values: [String: LUIExtensionValue] = [:]) throws {
        guard let eventOwner else { return }
        try backend.performExtensionEvent(node: nodeID, name: name, values: values, from: eventOwner)
    }

    /// A context rooted at any node in the tree — lets a composite view
    /// (e.g. a flattened row list rendering each row's real node) read
    /// properties and emit through the context API for nodes that are not
    /// its direct child.
    public func context(of nodeID: Int) -> LUIAppleExtensionViewContext {
        LUIAppleExtensionViewContext(nodeID: nodeID, backend: backend, eventOwner: eventOwner)
    }

    /// The full view of any node in the tree — for bail-out rows inside a
    /// folded composite that must fall back to the real mounted subtree.
    public func nodeView(of nodeID: Int) -> AnyView {
        backend.anyNodeView(nodeID: nodeID)
    }

    /// A subtree-content stamp for measure caches and flat-list probes:
    /// folds every descendant's mutation revision, so it changes whenever
    /// anything under the node commits and stays equal when only nodes
    /// outside the subtree do. The fold is maintained at commit time, so
    /// reading it in a View body subscribes to one stored key path per
    /// node instead of traversing — and subscribing to — the whole
    /// subtree on every evaluation.
    public func measureStamp(of nodeID: Int) -> Int {
        backend.extensionModel(id: nodeID)?.subtreeStamp
            ?? backend.model(id: nodeID)?.subtreeStamp
            ?? -1
    }
}

struct LUIExtensionNodeState {
    let identifier: String
    let fingerprint: String
    var parent: Int?
    var children: [Int]
    var properties: [String: LUIWireValue]
}

@Observable
@MainActor
final class LUIExtensionNodeModel: Identifiable {
    let id: Int
    let identifier: String
    let fingerprint: String
    @ObservationIgnored private var storedParent: Int?
    @ObservationIgnored private var storedChildren: [Int]
    @ObservationIgnored private var storedProperties: [String: LUIWireValue]
    @ObservationIgnored private var storedRevision = 0
    /// Fold of this node's revision and all descendants' stamps,
    /// maintained at commit time — same contract as
    /// `LUINodeModel.subtreeStamp`.
    @ObservationIgnored private var storedSubtreeStamp = 0

    var parent: Int? {
        access(keyPath: \.parent)
        return storedParent
    }
    var children: [Int] {
        access(keyPath: \.children)
        return storedChildren
    }
    /// Kept in wire form; values convert on read.
    var properties: [String: LUIWireValue] {
        access(keyPath: \.properties)
        return storedProperties
    }
    var revision: Int {
        access(keyPath: \.revision)
        return storedRevision
    }
    var subtreeStamp: Int {
        access(keyPath: \.subtreeStamp)
        return storedSubtreeStamp
    }

    init(id: Int, state: LUIExtensionNodeState) {
        self.id = id
        identifier = state.identifier
        fingerprint = state.fingerprint
        storedParent = state.parent
        storedChildren = state.children
        storedProperties = state.properties
    }

    func property(_ name: String) -> LUIExtensionValue? {
        properties[name]?.extensionValue
    }

    func stage(state: LUIExtensionNodeState) -> LUIModelChanges {
        var changes: LUIModelChanges = []
        if storedParent != state.parent {
            storedParent = state.parent
            changes.insert(.parent)
        }
        if storedChildren != state.children {
            storedChildren = state.children
            changes.insert(.children)
        }
        if storedProperties != state.properties {
            storedProperties = state.properties
            changes.insert(.properties)
        }
        if !changes.isEmpty {
            storedRevision += 1
            changes.insert(.revision)
        }
        return changes
    }

    /// Same contract as `LUINodeModel.stageSubtreeStamp` — staged after
    /// every descendant carries its fresh stamp.
    func stageSubtreeStamp(_ stamp: Int) -> LUIModelChanges {
        guard storedSubtreeStamp != stamp else { return [] }
        storedSubtreeStamp = stamp
        return [.subtreeStamp]
    }

    func invalidateSubtreeStamp() {
        storedSubtreeStamp &+= 1
        withMutation(keyPath: \.subtreeStamp) {}
    }

    func publish(_ changes: LUIModelChanges) {
        if changes.contains(.properties) { withMutation(keyPath: \.properties) {} }
        if changes.contains(.children) { withMutation(keyPath: \.children) {} }
        if changes.contains(.parent) { withMutation(keyPath: \.parent) {} }
        if changes.contains(.subtreeStamp) { withMutation(keyPath: \.subtreeStamp) {} }
        if changes.contains(.revision) { withMutation(keyPath: \.revision) {} }
    }
}

extension LUIExtensionValue {
    var wireValue: LUIWireValue {
        switch self {
        case let .string(value): .string(value)
        case let .bool(value): .bool(value)
        case let .int(value): .int(value)
        case let .double(value): .double(value)
        }
    }
}

extension LUIWireValue {
    var extensionValue: LUIExtensionValue {
        switch self {
        case let .string(value): .string(value)
        case let .bool(value): .bool(value)
        case let .int(value): .int(value)
        case let .double(value): .double(value)
        case .paintOps: preconditionFailure("paint operations are not extension values")
        }
    }
}
