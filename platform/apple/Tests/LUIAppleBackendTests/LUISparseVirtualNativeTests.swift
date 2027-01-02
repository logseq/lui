#if os(macOS)
  import AppKit
  import Darwin
  import Foundation
  import SwiftUI
  import Testing
  @testable import LUIAppleBackend

  private typealias SparsePatch = @convention(c) (UnsafePointer<CChar>?) -> Void
  private typealias SparseStart = @convention(c) (SparsePatch?, Int32, Int32) -> Int32
  private typealias SparseStop = @convention(c) () -> Int32
  private typealias SparseNode = @convention(c) (Int64) -> Int32
  private typealias SparseVersion = @convention(c) () -> Int32
  private typealias SparseWindow =
    @convention(c) (Int64, Int64, Int64, Int64, UnsafePointer<Int64>?, Int32) -> Int32
  private typealias SparseText = @convention(c) (Int64, UnsafePointer<CChar>?, Int32) -> Int32

  nonisolated(unsafe) private var sparseActive: SparseNativeHarness?
  nonisolated(unsafe) private let sparseReceive: SparsePatch = { source in
    guard let source else { return }
    let json = String(cString: source)
    MainActor.assumeIsolated { sparseActive?.receive(json) }
  }

  @MainActor
  private final class SparseNativeHarness {
    let backend = LUIAppleBackend()
    let library: UnsafeMutableRawPointer
    let stop: SparseStop
    let press: SparseNode
    let windowEvent: SparseWindow
    let textEvent: SparseText
    let resync: SparseStop
    /// Assigned in `init` after `self` exists: its callbacks capture `self`
    /// so every tick and delay query joins the `callOCaml` depth tracking.
    var clock: LUIRuntimeClock!
    var errors: [String] = []
    var events: [LUIEvent] = []
    var snapshotBatches: [String]?
    var measurements: [[String: Any]] = []
    var hosting: NSHostingView<LUISwiftUIRoot>!
    var window: NSWindow!

    /// Depth of active OCaml runtime calls: `lui_ocaml_*` exports plus the
    /// patch callback, which runs while the runtime lock is held. The bridge
    /// forbids re-entering an export inside the patch callback (the lock is
    /// not recursive: a nested call aborts with EDEADLK), so events emitted
    /// while `ocamlDepth > 0` are queued in `pendingDispatches` and delivered
    /// once the outermost call returns.
    var ocamlDepth = 0
    var pendingDispatches: [LUIEvent] = []
    var clockDirty = false

    init(path: String, negotiate: Bool = true) throws {
      guard let library = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
        throw NSError(
          domain: "SparseNativeTest", code: 1,
          userInfo: [NSLocalizedDescriptionKey: String(cString: dlerror())])
      }
      self.library = library
      func load<T>(_ name: String, _: T.Type) throws -> T {
        guard let symbol = dlsym(library, name) else {
          throw NSError(
            domain: "SparseNativeTest", code: 2,
            userInfo: [NSLocalizedDescriptionKey: "missing \(name)"])
        }
        return unsafeBitCast(symbol, to: T.self)
      }
      let start = try load("lui_ocaml_start", SparseStart.self)
      stop = try load("lui_ocaml_stop", SparseStop.self)
      resync = try load("lui_ocaml_resync", SparseStop.self)
      press = try load("lui_ocaml_press", SparseNode.self)
      textEvent = try load("lui_ocaml_text_changed_utf8", SparseText.self)
      windowEvent = try load("lui_ocaml_virtual_window", SparseWindow.self)
      typealias ClockTick = @convention(c) (Double) -> Int32
      typealias ClockDelay = @convention(c) () -> Double
      let rawTick = try load("lui_ocaml_clock_tick", ClockTick.self)
      let rawDelay = try load("lui_ocaml_clock_next_delay", ClockDelay.self)
      let version =
        dlsym(library, "lui_ocaml_virtual_rows_version").map {
          unsafeBitCast($0, to: SparseVersion.self)()
        } ?? 0
      backend.onEvent = { [weak self] event in self?.dispatch(event) }
      sparseActive = self
      clock = LUIRuntimeClock(
        tick: { [weak self] now in self?.callOCaml { rawTick(now) } ?? 0 },
        nextDelay: { [weak self] in self?.callOCaml { rawDelay() } ?? -1 })
      let result = callOCaml {
        start(sparseReceive, 1, negotiate && version == 1 ? 258 : 2)
      }
      #expect(result == 1)
      clock.reschedule()
      try checkErrors()
      let root = try #require(backend.rootIDs.first)
      _ = NSApplication.shared
      hosting = NSHostingView(rootView: LUISwiftUIRoot(backend: backend, rootID: root))
      window = NSWindow(
        contentRect: NSRect(x: -10000, y: 0, width: 800, height: 600),
        styleMask: [.titled, .closable], backing: .buffered, defer: false)
      window.contentView = hosting
      window.orderFrontRegardless()
    }

    /// Runs `body` inside an OCaml runtime call and, once the outermost call
    /// returns, delivers every event queued while the runtime lock was held.
    @discardableResult
    func callOCaml<T>(_ body: () -> T) -> T {
      ocamlDepth += 1
      let result = body()
      ocamlDepth -= 1
      if ocamlDepth == 0 { drainDispatches() }
      return result
    }

    /// The patch callback runs while the runtime lock is held; it marks
    /// `ocamlDepth` only so `dispatch` queues instead of re-entering exports.
    /// Draining happens in `callOCaml`, which knows when no export is active.
    func receive(_ json: String) {
      ocamlDepth += 1
      defer { ocamlDepth -= 1 }
      if snapshotBatches != nil {
        snapshotBatches!.append(json)
        return
      }
      do { try backend.apply(json: json) } catch {
        errors.append(String(describing: error))
        try? json.write(
          toFile: "/tmp/lui-apple-sparse-invalid-batch.json", atomically: true, encoding: .utf8)
      }
    }

    func drainDispatches() {
      while !pendingDispatches.isEmpty {
        deliver(pendingDispatches.removeFirst())
      }
      if clockDirty {
        clockDirty = false
        clock.reschedule()
      }
    }

    func restoreAuthoritativeSnapshot() throws {
      let previousSource = try #require(list)
      let previousIDs = Set(ids)
      let previousGeneration = backend.generation
      snapshotBatches = []
      #expect(callOCaml { resync() } == 1)
      let batches = try #require(snapshotBatches)
      snapshotBatches = nil
      #expect(!batches.isEmpty)
      // Recover through the production API while keeping the live host and
      // backend. Replacing both tears down nested hosting graphs during reset.
      for batch in batches { try backend.applySnapshot(json: batch) }
      #expect(backend.generation == previousGeneration)
      #expect(Set(ids) == previousIDs)
      #expect(list !== previousSource)
      #expect(window.contentView === hosting)
    }

    func dispatch(_ event: LUIEvent) {
      events.append(event)
      // Any call may schedule, cancel, pause or fire timers: rearm the
      // clock after each delivered event, deferred like the event itself
      // while the runtime lock is held.
      if ocamlDepth > 0 {
        pendingDispatches.append(event)
        clockDirty = true
        return
      }
      deliver(event)
      clock.reschedule()
    }

    /// Delivers one backend event through its `lui_ocaml_*` export. Must run
    /// with `ocamlDepth == 0`; `callOCaml` drains the queue this fills.
    func deliver(_ event: LUIEvent) {
      switch event {
      case .virtualWindow(let node, let generation, let first, let last, let pins):
        let ids = pins.map(Int64.init)
        let result = callOCaml {
          ids.withUnsafeBufferPointer {
            windowEvent(
              Int64(node), Int64(generation), Int64(first), Int64(last),
              $0.baseAddress, Int32($0.count))
          }
        }
        if result != 1 { errors.append("virtual window rejected: \(event)") }
      case .press(let node): _ = callOCaml { press(Int64(node)) }
      case .textChanged(let node, let text):
        text.withCString { cString in
          _ = callOCaml { textEvent(Int64(node), cString, Int32(text.utf8.count)) }
        }
      default: break
      }
    }

    func close() {
      window.orderOut(nil)
      window.contentView = nil
      backend.onEvent = nil
      clock.cancel()
      _ = callOCaml { stop() }
      sparseActive = nil
      // The process owns the OCaml runtime; unloading its code is unsafe.
    }

    func checkErrors() throws {
      #expect(errors.isEmpty)
      if !errors.isEmpty { throw Failure.errors(errors) }
    }
    enum Failure: Error {
      case errors([String])
      case timeout(String)
    }

    func pump(until name: String, timeout: Duration = .seconds(8), _ predicate: () -> Bool) async throws {
      let deadline = ContinuousClock.now + timeout
      repeat {
        hosting.layoutSubtreeIfNeeded()
        try checkErrors()
        if predicate() { return }
        try await Task.sleep(for: .milliseconds(15))
      } while ContinuousClock.now < deadline
      let diagnostic =
        "\(name)\n\(backend.debugModelCounts)\nindices=\(indices)\noffset=\(scroll?.contentView.bounds.minY ?? -1) height=\(documentHeight)\ntarget=\(String(describing: list?.property(.virtualScrollIndex))) token=\(String(describing: list?.scrollToken))\n\(events.suffix(20))"
      print("Apple bounded rows timeout:\n\(diagnostic)")
      try? diagnostic.write(
        toFile: "/tmp/lui-apple-sparse-timeout.txt", atomically: true, encoding: .utf8)
      throw Failure.timeout(name)
    }

    var ids: [Int] {
      var stack = backend.rootIDs
      var found: [Int] = []
      while let id = stack.popLast() {
        found.append(id)
        if let model = backend.model(id: id) { stack += model.children }
      }
      return found
    }
    func identified(_ identifier: String) throws -> Int {
      try #require(
        ids.first {
          backend.model(id: $0)?.property(.accessibilityIdentifier)?.stringValue == identifier
        })
    }
    var list: LUINodeModel? {
      ids.compactMap { backend.model(id: $0) }.first { $0.kind == .virtualList }
    }
    var indices: [Int] {
      guard let text = list?.property(.virtualIndices)?.stringValue,
        let data = text.data(using: .utf8),
        let indices = try? JSONDecoder().decode([Int].self, from: data)
      else { return [] }
      return indices
    }
    func action(_ identifier: String) throws {
      try backend.performPress(node: identified(identifier))
      try checkErrors()
    }
    func descendants<T: NSView>(_ type: T.Type, in root: NSView? = nil) -> [T] {
      guard let root = root ?? hosting else { return [] }
      return ((root as? T).map { [$0] } ?? []) + root.subviews.flatMap { descendants(type, in: $0) }
    }
    var scroll: NSScrollView? { descendants(NSScrollView.self).first { $0.documentView != nil } }
    func editor(_ value: String) -> NSTextField? {
      descendants(NSTextField.self).first { $0.stringValue == value && $0.isEditable }
    }
    func scrollTo(
      _ y: @autoclosure () -> CGFloat, from viewport: String, matching ready: (Int, [Int]) -> Bool
    ) async throws {
      // Model patches arrive before SwiftUI restores the scroll anchor for that
      // generation. Moving the clip view earlier can be undone by that restore.
      let model = try #require(list)
      let generation = try #require(model.property(.virtualGeneration)?.intValue)
      try await pump(until: viewport) {
        events.contains {
          if case .virtualWindow(let node, let current, let first, _, let pins) = $0 {
            return node == model.id && current == generation && ready(first, pins)
          }
          return false
        }
      }
      let scroll = try #require(scroll)
      scroll.contentView.scroll(to: NSPoint(x: 0, y: y()))
      scroll.reflectScrolledClipView(scroll.contentView)
    }
    var documentHeight: CGFloat { scroll?.documentView?.bounds.height ?? 0 }
    func bounded(_ maximum: Int = 300) {
      #expect(ids.count < maximum)
      #expect(list?.children.count ?? Int.max < 80)
      #expect(descendants(NSTextField.self).count < 80)
    }
    func agentRoundTrip() async throws {
      let agent = LUINativeAgent(library: library, recovery: LUINativeRefusalRecovery(library: library))
      let answer: (String) -> String = { request in self.callOCaml { agent.answer(request) } }
      let hello = answer(#"{"op":"hello"}"#)
      #expect(hello.contains(#""protocol":"lui-agent""#), "\(hello)")
      #expect(answer("nope").hasPrefix(#"{"ok":false"#))
      let loadNode = try identified("sparse-load")
      let load = answer(#"{"op":"press","selector":"prop:accessibility-identifier=sparse-load"}"#)
      let loadData = try #require(load.data(using: .utf8), "\(load)")
      let loadObject = try JSONSerialization.jsonObject(with: loadData)
      let loadReply = try #require(loadObject as? [String: Any], "\(load)")
      #expect(loadReply["ok"] as? Bool == true, "\(load)")
      #expect(loadReply["op"] as? String == "press", "\(load)")
      #expect((loadReply["node"] as? NSNumber)?.intValue == loadNode, "\(load)")
      #expect(list?.property(.virtualTotalCount)?.intValue == 100000)
      let server = try LUIAgentServer { answer($0) }
      defer { server.stop() }
      try await pump(until: "lui-agent listener ready") { server.port != nil || server.failure != nil }
      let port = try #require(server.port)
      let clear = #"{"op":"press","selector":"prop:accessibility-identifier=sparse-clear"}"#
      let oversized = String(repeating: "x", count: LUIAgentServer.maxLine + 1)
      let largest = String(repeating: "x", count: LUIAgentServer.maxLine)
      let replies = try await Task.detached {
        try agentExchange(port: port, requests: [clear, oversized, largest, #"{"op":"hello"}"#])
      }.value
      #expect(replies.count == 4)
      #expect(replies.first?.hasPrefix(#"{"ok":true,"op":"press""#) == true, "\(replies)")
      #expect(replies.dropFirst().first == #"{"error":"lui: agent request exceeds 1 MiB","ok":false}"#)
      #expect(replies.dropFirst(2).first?.hasPrefix(#"{"ok":false,"error":"bad request"#) == true, "\(replies)")
      #expect(replies.last?.hasPrefix(#"{"ok":true,"op":"hello","protocol":"lui-agent""#) == true, "\(replies)")
      try await pump(until: "lui-agent clear applied") {
        list?.property(.virtualTotalCount)?.intValue == 0
      }
    }

    func checkpoint(_ label: String) throws {
      let entry: [String: Any] = [
        "phase": label, "nodes": ids.count,
        "rowRoots": list?.children.count ?? 0, "nativeFields": descendants(NSTextField.self).count,
        "indices": indices, "offset": scroll?.contentView.bounds.minY ?? 0,
      ]
      measurements.append(entry)
      print(
        "Apple bounded rows \(label): nodes=\(entry["nodes"]!) rows=\(entry["rowRoots"]!) nativeFields=\(entry["nativeFields"]!)"
      )
      if let path = ProcessInfo.processInfo.environment["LUI_APPLE_BOUNDED_REPORT"] {
        try JSONSerialization.data(
          withJSONObject: measurements, options: [.prettyPrinted, .sortedKeys]
        ).write(to: URL(fileURLWithPath: path))
      }
    }
  }

  @MainActor
  @Suite("Actual OCaml SwiftUI bounded rows", .serialized)
  struct LUISparseVirtualNativeTests {
    @Test("real 100k source stays bounded through scroll, focus, IME, reorder and repeated clear")
    func actualOCaml100kLifecycle() async throws {
      guard let path = ProcessInfo.processInfo.environment["LUI_APPLE_BOUNDED_LIBRARY"] else {
        return  // CI runs this explicitly with the portable fixture path.
      }
      let h = try SparseNativeHarness(path: path)
      defer { h.close() }
      try await h.pump(until: "initial empty source") { h.list != nil }
      let idle = h.ids.count
      for cycle in 0..<2 {
        try h.action("sparse-load")
        try await h.pump(until: "100k source bounded initial window") {
          h.list?.property(.virtualTotalCount)?.intValue == 100000 && !h.indices.isEmpty
            && h.documentHeight > 3_000_000 && h.editor("draft-2") != nil
        }
        h.bounded()
        #expect(h.documentHeight > 3_000_000)
        try h.checkpoint("loaded-\(cycle)")
        let field = try #require(h.editor("draft-2"))
        field.selectText(nil)
        let input = try #require(field.currentEditor() as? NSTextView)
        input.setSelectedRange(NSRange(location: 2, length: 0))
        input.setMarkedText(
          "你", selectedRange: NSRange(location: 1, length: 0),
          replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(input.hasMarkedText())
        try h.action("sparse-reorder")
        try await h.pump(until: "stationary top retains the editor moved to logical index99999") {
          h.indices.contains(99999) && field.currentEditor() === input
        }
        #expect((h.scroll?.contentView.bounds.minY ?? 10000) < 1000)
        #expect(input.hasMarkedText())
        try h.action("sparse-reorder")
        try await h.pump(until: "focused row returns to index2 without remount") {
          h.indices.contains(2) && field.currentEditor() === input
        }
        try await h.scrollTo(h.documentHeight - 320, from: "pinned top after reorder") {
          first, pins in first == 0 && !pins.isEmpty
        }
        try await h.pump(until: "bottom requested without spanning focused pin") {
          h.indices.contains(99999)
        }
        h.bounded()
        #expect(field.currentEditor() === input)
        #expect(input.hasMarkedText())
        #expect(
          h.events.contains {
            if case .virtualWindow(_, _, let first, _, let pins) = $0 {
              return first > 99000 && !pins.isEmpty
            }
            return false
          })
        try h.action("sparse-reorder")
        try await h.pump(until: "reordered focused row retains native identity") {
          h.indices.contains(99999) && field.currentEditor() === input
        }
        #expect(input.hasMarkedText())
        input.unmarkText()
        h.window.makeFirstResponder(nil)
        try h.action("sparse-variable")
        try await h.pump(until: "variable rows laid out") { h.documentHeight > 3_000_000 }
        try await h.scrollTo(0, from: "unfocused variable rows near bottom") {
          first, pins in first > 99000 && pins.isEmpty
        }
        try await h.pump(until: "native scroll returns to top") { h.indices.contains(0) }
        h.bounded()
        let farEventStart = h.events.count
        try h.action("sparse-target-bottom")
        let farList = try #require(h.list)
        let farToken = try #require(farList.scrollToken)
        // Variable-row measurement retargets the default native animation.
        // Keep this wait bounded without weakening the native completion gate.
        try await h.pump(until: "far scroll target has actual geometry", timeout: .seconds(30)) {
          h.indices.contains(99999) && (h.scroll?.contentView.bounds.minY ?? 0) > 1_000_000
            && h.events.dropFirst(farEventStart).contains {
              if case .scrollCompleted(let node, let token, let outcome) = $0 {
                return node == farList.id && token == farToken && outcome == "succeeded"
              }
              return false
            }
        }
        try await h.pump(until: "accepted native composition survives eviction and remount") {
          h.editor("dr你aft-2") != nil
        }
        try h.checkpoint("bottom-\(cycle)")
        h.bounded()
        let requestsBeforeResync = h.events.filter {
          if case .virtualWindow = $0 { return true }
          return false
        }.count
        try h.restoreAuthoritativeSnapshot()
        try await h.pump(until: "authoritative snapshot reissues current viewport") {
          h.events.filter {
            if case .virtualWindow = $0 { return true }
            return false
          }.count > requestsBeforeResync
        }
        h.bounded()
        try h.action("sparse-shrink")
        try await h.pump(until: "shrunk count and geometry") {
          h.list?.property(.virtualTotalCount)?.intValue == 10 && h.indices.allSatisfy { $0 < 10 }
            && h.scroll != nil && h.documentHeight < 1000
        }
        try h.action("sparse-clear")
        // The next load must start with an empty native viewport as well as an
        // empty model, or it can inherit the previous cycle's bottom offset.
        try await h.pump(until: "clear cycle \(cycle) returns model and native viewport to idle") {
          h.list?.property(.virtualTotalCount)?.intValue == 0 && h.ids.count == idle
            && h.descendants(NSTextField.self).isEmpty
            && h.scroll?.contentView.bounds.minY == 0
        }
        #expect(h.indices.isEmpty)
        #expect(h.list?.children.isEmpty == true)
        try h.checkpoint("cleared-\(cycle)")
        h.bounded()
      }
      try await h.agentRoundTrip()
      #expect(
        h.events.contains {
          if case .virtualWindow = $0 { return true }
          return false
        })
      #expect(h.clock.isAvailable)
      let status = try h.identified("clock-status")
      #expect(h.backend.model(id: status)?.property(.text)?.stringValue == "idle")
      try h.action("clock-arm")
      #expect(h.backend.model(id: status)?.property(.text)?.stringValue == "armed")
      try await h.pump(until: "application clock fires the 500 ms timer from a host wakeup") {
        h.backend.model(id: status)?.property(.text)?.stringValue == "expired"
      }
      try h.checkErrors()
    }
  }

  // Blocking loopback client for LUIAgentServer; run it off the main actor.
  private func agentExchange(port: UInt16, requests: [String]) throws -> [String] {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw POSIXError(.EIO) }
    defer { close(fd) }
    var timeout = timeval(tv_sec: 10, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let connected = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard connected == 0 else { throw POSIXError(.ECONNREFUSED) }
    let payload = Array(requests.map { $0 + "\n" }.joined().utf8)
    var sent = 0
    while sent < payload.count {
      let count = payload[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
      guard count > 0 else { throw POSIXError(.EPIPE) }
      sent += count
    }
    var received: [UInt8] = []
    var lines = 0
    var chunk = [UInt8](repeating: 0, count: 4096)
    while lines < requests.count {
      let count = read(fd, &chunk, chunk.count)
      guard count > 0 else { throw POSIXError(.ECONNRESET) }
      received += chunk[0..<count]
      lines += chunk[0..<count].filter { $0 == 0x0A }.count
    }
    return String(decoding: received, as: UTF8.self).split(separator: "\n").map(String.init)
  }
#endif
