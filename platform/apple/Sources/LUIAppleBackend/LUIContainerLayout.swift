import SwiftUI

enum LUITrack: Equatable {
    case auto, fixed(CGFloat), fraction(CGFloat)
}

enum LUIColumnSpec: Equatable {
    case adaptive(CGFloat), tracks([LUITrack])
}

enum LUIQueryTarget: Equatable {
    case row, column, columns(Int)
}

struct LUIQueryRule: Equatable {
    var width: CGFloat
    var height: CGFloat
    var target: LUIQueryTarget

    func matches(_ size: ProposedViewSize) -> Bool {
        (size.width ?? 0) >= width && (size.height ?? 0) >= height
    }
}

enum LUILayoutInputs {
    private static func number(_ token: Substring, min: Int = 0, max: Int = 1_000_000) -> Int? {
        guard token.utf8.count <= 7, token.first != "0" || token == "0",
              token.utf8.allSatisfy({ (48...57).contains($0) }),
              let number = Int(token), (min...max).contains(number) else { return nil }
        return number
    }

    private static func parse<T>(_ source: String, by separator: Character,
                                 _ decode: (Substring) -> T?) -> [T]? {
        guard !source.isEmpty, source.utf8.count <= 1024 * 23 else { return nil }
        var values: [T] = []
        for token in source.split(separator: separator, omittingEmptySubsequences: false) {
            guard values.count < 1024, let value = decode(token) else { return nil }
            values.append(value)
        }
        return values
    }

    static func tracks(_ source: String) -> [LUITrack]? {
        parse(source, by: " ") { token in
            if token == "auto" { return .auto }
            if token.hasSuffix("px"), let n = number(token.dropLast(2)) { return .fixed(CGFloat(n)) }
            if token.hasSuffix("fr"), let n = number(token.dropLast(2), min: 1) { return .fraction(CGFloat(n)) }
            return nil
        }
    }

    static func columns(_ source: String) -> LUIColumnSpec? {
        if source.hasPrefix("adaptive("), source.last == ")",
           let n = number(source.dropFirst(9).dropLast(), min: 1) {
            return .adaptive(CGFloat(n))
        }
        return tracks(source).map(LUIColumnSpec.tracks)
    }

    static func rules(_ source: String, grid: Bool) -> [LUIQueryRule]? {
        parse(source, by: ",") { token in
            let fields = token.split(separator: ":", omittingEmptySubsequences: false)
            guard fields.count == 3, let w = number(fields[0]), let h = number(fields[1]) else { return nil }
            let target: LUIQueryTarget
            if grid, let count = number(fields[2], min: 1, max: 1024) { target = .columns(count) }
            else if !grid, fields[2] == "row" { target = .row }
            else if !grid, fields[2] == "column" { target = .column }
            else { return nil }
            return LUIQueryRule(width: CGFloat(w), height: CGFloat(h), target: target)
        }
    }
}

struct LUIItemSizing: Equatable {
    var fullWidth: Bool
    var width: CGFloat?
    var height: CGFloat?
    var minWidth: CGFloat?
    var maxWidth: CGFloat?
    var minHeight: CGFloat?
    var maxHeight: CGFloat?
    var basis: CGFloat?
    var grow: CGFloat
    var shrink: CGFloat?
    var rows: Int?
    var columns: Int?

    init(_ properties: [LUIProperty: LUIWireValue] = [:]) {
        func length(_ key: LUIProperty) -> CGFloat? { properties[key]?.intValue.map { CGFloat($0) } }
        fullWidth = properties[.width]?.stringValue == "100%"
        width = length(.width)
        height = length(.height)
        minWidth = length(.minWidth)
        maxWidth = length(.maxWidth)
        minHeight = length(.minHeight)
        maxHeight = length(.maxHeight)
        basis = length(.flexBasis)
        grow = CGFloat(properties[.grow]?.doubleValue ?? 0)
        shrink = properties[.shrink]?.doubleValue.map { CGFloat($0) }
        rows = properties[.gridRowSpan]?.intValue
        columns = properties[.gridColumnSpan]?.intValue
    }
}

struct LUIItemSizingKey: LayoutValueKey {
    static let defaultValue = LUIItemSizing()
}

struct LUIAllocatedItemKey: EnvironmentKey {
    static let defaultValue: Int? = nil
}

extension EnvironmentValues {
    var luiAllocatedItem: Int? {
        get { self[LUIAllocatedItemKey.self] }
        set { self[LUIAllocatedItemKey.self] = newValue }
    }
}

struct LUIContainerLayout: Layout {
    enum Mode {
        case grid(LUIColumnSpec?, [LUITrack], Int)
        case stack(horizontal: Bool, wrap: Bool)
    }
    let mode: Mode
    let rules: [LUIQueryRule]
    let gap: CGFloat
    let main: String
    let cross: String
    let constrainedHeight: Bool
    let borderInset: CGFloat

    @MainActor init(_ model: LUINodeModel) {
        let grid = model.kind == .grid
        if grid {
            mode = .grid(model.property(.gridTemplateColumns)?.stringValue.flatMap(LUILayoutInputs.columns),
                         model.property(.gridTemplateRows)?.stringValue.flatMap(LUILayoutInputs.tracks) ?? [],
                         model.property(.columns)?.intValue ?? 0)
        } else {
            mode = .stack(horizontal: model.kind == .row && model.property(.orientation)?.stringValue != "vertical",
                          wrap: model.property(.flexWrap)?.stringValue == "wrap")
        }
        rules = model.property(.containerQuery)?.stringValue.flatMap { LUILayoutInputs.rules($0, grid: grid) } ?? []
        gap = CGFloat(model.property(.gap)?.intValue ?? 0)
        main = model.property(.main)?.stringValue ?? "start"
        cross = model.property(.cross)?.stringValue ?? "start"
        borderInset = 2 * CGFloat(model.property(.borderWidth)?.intValue ?? 0)
        constrainedHeight = model.surfaceHeight != nil || model.surfaceMaxHeight != nil ||
            model.derived.grow > 0 || ["vertical", "both"].contains(model.containerRelativeFrame ?? "")
    }

    @MainActor static func active(_ model: LUINodeModel) -> Bool {
        if model.property(.containerQuery) != nil { return true }
        if model.kind == .grid {
            return model.property(.gridTemplateColumns) != nil || model.property(.gridTemplateRows) != nil ||
                model.childData.layout.values.contains { $0.derived.item.rows != nil || $0.derived.item.columns != nil }
        }
        return model.property(.flexLayout)?.boolValue == true || model.property(.flexWrap)?.stringValue == "wrap" ||
            model.childData.layout.values.contains { $0.derived.item.basis != nil || $0.derived.item.shrink != nil }
    }

    struct Plan {
        var size: CGSize
        var frames: [CGRect]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        plan(proposal, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = plan(ProposedViewSize(width: bounds.width, height: constrainedHeight ? bounds.height : nil), subviews)
        for (child, frame) in zip(subviews, layout.frames) {
            child.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                        anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func plan(_ proposal: ProposedViewSize, _ children: Subviews) -> Plan {
        func finite(_ value: CGFloat?) -> CGFloat? { value.flatMap { $0.isFinite ? max(0, $0) : nil } }
        let size = ProposedViewSize(width: finite(proposal.width),
                                    height: constrainedHeight ? finite(proposal.height) : nil)
        // SwiftUI draws the border over the padded proposal.
        let content = ProposedViewSize(width: size.width.map { max(0, $0 - borderInset) },
                                       height: size.height.map { max(0, $0 - borderInset) })
        let target = rules.last { $0.matches(content) }?.target
        let items = children.map { $0[LUIItemSizingKey.self] }
        switch mode {
        case let .grid(columns, rows, count):
            let spec: LUIColumnSpec?
            if case let .columns(n) = target { spec = .tracks(Array(repeating: .fraction(1), count: n)) }
            else { spec = columns }
            let tracks: [LUITrack]
            switch spec {
            case .adaptive(let minWidth):
                let n = max(1, floor(((size.width ?? 0) + gap) / (minWidth + gap)))
                tracks = Array(repeating: .fraction(1), count: Int(min(n, 1_000_000)))
            case .tracks(let explicit): tracks = explicit
            case nil:
                let n = count > 0 ? count : max(1, items.count)
                tracks = Array(repeating: .fraction(1), count: min(n, 1_000_000))
            }
            return grid(size, children, items, tracks, rows)
        case let .stack(horizontal, wrap):
            return flex(size, children, items, target.map { $0 == .row } ?? horizontal, wrap)
        }
    }

    private struct Cell {
        let x: Range<Int>
        let y: Range<Int>
    }

    private func grid(_ size: ProposedViewSize, _ children: Subviews, _ items: [LUIItemSizing],
                      _ columns: [LUITrack], _ rows: [LUITrack]) -> Plan {
        var free = Array(repeating: 0, count: columns.count)
        var x = 0, y = 0
        let cells = items.map { item in
            let width = min(columns.count, item.columns ?? 1)
            let height = item.rows ?? 1
            while true {
                if x + width > columns.count { x = 0; y += 1 }
                guard let blocked = (x..<(x + width)).first(where: { free[$0] > y }) else { break }
                x = blocked + 1
            }
            let cell = Cell(x: x..<(x + width), y: y..<(y + height))
            for i in cell.x { free[i] = y + height }
            x += width
            return cell
        }
        var rowTracks = rows
        rowTracks += Array(repeating: .auto, count: max(0, (free.max() ?? 0) - rows.count))
        let horizontal = tracks(columns, size.width, cells.map(\.x)) { i in
            items[i].width ?? children[i].sizeThatFits(.unspecified).width
        }
        let vertical = tracks(rowTracks, size.height, cells.map(\.y)) { i in
            let width = items[i].width ?? horizontal.extent(cells[i].x)
            return items[i].height ?? children[i].sizeThatFits(.init(width: width, height: nil)).height
        }
        let frames = cells.enumerated().map { index, cell in
            CGRect(x: horizontal.starts[cell.x.lowerBound], y: vertical.starts[cell.y.lowerBound],
                   width: items[index].width ?? horizontal.extent(cell.x),
                   height: items[index].height ?? vertical.extent(cell.y))
        }
        return Plan(size: CGSize(width: size.width ?? horizontal.total, height: size.height ?? vertical.total), frames: frames)
    }

    private struct AxisTracks {
        var starts: [CGFloat]
        var gap: CGFloat
        var total: CGFloat { max(0, (starts.last ?? 0) - gap) }
        func extent(_ range: Range<Int>) -> CGFloat { starts[range.upperBound] - starts[range.lowerBound] - gap }
    }

    private func tracks(_ specs: [LUITrack], _ available: CGFloat?, _ spans: [Range<Int>],
                        measure: (Int) -> CGFloat) -> AxisTracks {
        var lengths = Array(repeating: CGFloat.zero, count: specs.count)
        var weights = lengths
        for (index, track) in specs.enumerated() {
            switch track {
            case .fixed(let value): lengths[index] = value
            case .fraction(let weight): weights[index] = weight
            case .auto: break
            }
        }
        for (index, range) in spans.enumerated() {
            if available != nil && range.contains(where: { weights[$0] > 0 }) { continue }
            let flexible = range.filter { i in
                if case .fixed = specs[i] { return false }
                return true
            }
            if flexible.isEmpty { continue }
            let occupied = lengths[range].reduce(0, +) + CGFloat(range.count - 1) * gap
            let missing = max(0, measure(index) - occupied)
            for i in flexible { lengths[i] += missing / CGFloat(flexible.count) }
        }
        let sum = weights.reduce(0, +)
        if let available, sum > 0 {
            let remaining = max(0, available - lengths.reduce(0, +) - CGFloat(specs.count - 1) * gap)
            for i in weights.indices { lengths[i] += remaining * weights[i] / sum }
        }
        var starts: [CGFloat] = [0]
        for length in lengths { starts.append((starts.last ?? 0) + length + gap) }
        return AxisTracks(starts: starts, gap: gap)
    }

    private func flex(_ size: ProposedViewSize, _ children: Subviews, _ items: [LUIItemSizing],
                      _ horizontal: Bool, _ wrap: Bool) -> Plan {
        let limit = horizontal ? size.width : size.height
        let crossLimit = horizontal ? size.height : size.width
        let bases: [CGFloat] = items.enumerated().map { i, item in
            if let basis = item.basis ?? (horizontal ? item.width : item.height) { return basis }
            if horizontal, item.fullWidth, let limit { return limit }
            let natural = children[i].sizeThatFits(horizontal ? .init(width: nil, height: crossLimit)
                                                            : .init(width: crossLimit, height: nil))
            return horizontal ? natural.width : natural.height
        }
        func clamp(_ value: CGFloat, _ i: Int) -> CGFloat {
            let item = items[i]
            let low = horizontal ? item.minWidth : item.minHeight
            let high = horizontal ? item.maxWidth : item.maxHeight
            return max(low ?? 0, min(value, high ?? .infinity))
        }
        var lengths = bases.indices.map { clamp(bases[$0], $0) }
        var lines: [Range<Int>] = []
        var start = 0, used: CGFloat = 0
        for i in items.indices {
            if wrap, let limit, i > start, used + gap + lengths[i] > limit {
                lines.append(start..<i)
                start = i
                used = 0
            }
            used += lengths[i] + (i == start ? 0 : gap)
        }
        if start < items.count { lines.append(start..<items.count) }
        var frames = Array(repeating: CGRect.zero, count: items.count)
        var offset: CGFloat = 0, longest: CGFloat = 0
        for line in lines {
            let gaps = CGFloat(line.count - 1) * gap
            let available = limit ?? (lengths[line].reduce(0, +) + gaps)
            var remaining = available - gaps - lengths[line].reduce(0, +)
            let grow = remaining > 0
            func weight(_ i: Int) -> CGFloat {
                grow ? items[i].grow : (items[i].shrink ?? 1) * bases[i]
            }
            var active = line.filter { weight($0) > 0 }
            while abs(remaining) > 0.0001 && !active.isEmpty {
                let total = active.reduce(CGFloat.zero) { $0 + weight($1) }
                var next: [Int] = []
                for i in active {
                    let proposed = lengths[i] + remaining * (weight(i) / total)
                    lengths[i] = clamp(proposed, i)
                    if lengths[i] == proposed { next.append(i) }
                }
                remaining = available - gaps - lengths[line].reduce(0, +)
                if active.count == next.count { break }
                active = next
            }
            let sizes = line.map { i -> CGFloat in
                if let fixed = horizontal ? items[i].height : items[i].width { return fixed }
                if !horizontal, items[i].fullWidth, let crossLimit {
                    return max(items[i].minWidth ?? 0, min(crossLimit, items[i].maxWidth ?? .infinity))
                }
                let measured = children[i].sizeThatFits(horizontal ? .init(width: lengths[i], height: nil)
                                                                   : .init(width: nil, height: lengths[i]))
                return horizontal ? measured.height : measured.width
            }
            let depth = max(sizes.max() ?? 0, lines.count == 1 ? crossLimit ?? 0 : 0)
            let extra = max(0, remaining)
            var cursor: CGFloat = main == "end" ? extra : main == "center" ? extra / 2 : 0
            let between = main == "space_between" && line.count > 1 ? extra / CGFloat(line.count - 1) : 0
            for (i, measured) in zip(line, sizes) {
                let authored = horizontal ? items[i].height : items[i].width
                let extent = cross == "stretch" && authored == nil && (horizontal || !items[i].fullWidth) ? depth : measured
                let spare = depth - extent
                let pos = offset + (cross == "end" ? spare : cross == "center" ? spare / 2 : 0)
                frames[i] = horizontal ? CGRect(x: cursor, y: pos, width: lengths[i], height: extent)
                                       : CGRect(x: pos, y: cursor, width: extent, height: lengths[i])
                cursor += lengths[i] + gap + between
            }
            longest = max(longest, available)
            offset += depth + gap
        }
        let depth = crossLimit ?? max(0, offset - gap)
        let extent = limit ?? longest
        return Plan(size: horizontal ? CGSize(width: extent, height: depth) : CGSize(width: depth, height: extent),
                    frames: frames)
    }
}
