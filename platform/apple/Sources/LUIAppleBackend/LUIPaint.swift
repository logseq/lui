import SwiftUI

enum LUIPaintCommand: Decodable, Equatable {
    case moveTo(x: Double, y: Double)
    case lineTo(x: Double, y: Double)
    case cubicTo(x1: Double, y1: Double, x2: Double, y2: Double, x: Double, y: Double)
    case close

    private enum CodingKeys: String, CodingKey {
        case op, x, y, x1, y1, x2, y2
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        switch try values.decode(String.self, forKey: .op) {
        case "move-to":
            self = .moveTo(x: try values.decode(Double.self, forKey: .x), y: try values.decode(Double.self, forKey: .y))
        case "line-to":
            self = .lineTo(x: try values.decode(Double.self, forKey: .x), y: try values.decode(Double.self, forKey: .y))
        case "cubic-to":
            self = .cubicTo(
                x1: try values.decode(Double.self, forKey: .x1),
                y1: try values.decode(Double.self, forKey: .y1),
                x2: try values.decode(Double.self, forKey: .x2),
                y2: try values.decode(Double.self, forKey: .y2),
                x: try values.decode(Double.self, forKey: .x),
                y: try values.decode(Double.self, forKey: .y)
            )
        case "close":
            self = .close
        default:
            throw DecodingError.dataCorruptedError(forKey: .op, in: values, debugDescription: "unknown paint path command")
        }
    }

    var isFinite: Bool {
        switch self {
        case let .moveTo(x, y), let .lineTo(x, y):
            return x.isFinite && y.isFinite
        case let .cubicTo(x1, y1, x2, y2, x, y):
            return [x1, y1, x2, y2, x, y].allSatisfy(\.isFinite)
        case .close:
            return true
        }
    }
}

enum LUIPaintOperation: Decodable, Equatable {
    case strokePath(commands: [LUIPaintCommand], color: String, width: Double, cap: String, join: String)
    case fillPath(commands: [LUIPaintCommand], color: String)

    private enum CodingKeys: String, CodingKey {
        case op, commands, color, width, cap, join
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let commands = try values.decode([LUIPaintCommand].self, forKey: .commands)
        let color = try values.decode(String.self, forKey: .color)
        switch try values.decode(String.self, forKey: .op) {
        case "stroke-path":
            self = .strokePath(
                commands: commands,
                color: color,
                width: try values.decode(Double.self, forKey: .width),
                cap: try values.decode(String.self, forKey: .cap),
                join: try values.decode(String.self, forKey: .join)
            )
        case "fill-path":
            self = .fillPath(commands: commands, color: color)
        default:
            throw DecodingError.dataCorruptedError(forKey: .op, in: values, debugDescription: "unknown paint operation")
        }
    }

    var isValid: Bool {
        switch self {
        case let .strokePath(commands, color, width, cap, join):
            return !color.trimmingCharacters(in: .whitespaces).isEmpty
                && width.isFinite && width > 0
                && ["butt", "round", "square"].contains(cap)
                && ["miter", "round", "bevel"].contains(join)
                && commands.allSatisfy(\.isFinite)
        case let .fillPath(commands, color):
            return !color.trimmingCharacters(in: .whitespaces).isEmpty
                && commands.allSatisfy(\.isFinite)
        }
    }
}

private struct LUIPaintShape: Shape {
    let commands: [LUIPaintCommand]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for command in commands {
            switch command {
            case let .moveTo(x, y):
                path.move(to: CGPoint(x: x, y: y))
            case let .lineTo(x, y):
                path.addLine(to: CGPoint(x: x, y: y))
            case let .cubicTo(x1, y1, x2, y2, x, y):
                path.addCurve(
                    to: CGPoint(x: x, y: y),
                    control1: CGPoint(x: x1, y: y1),
                    control2: CGPoint(x: x2, y: y2)
                )
            case .close:
                path.closeSubpath()
            }
        }
        return path
    }
}

struct LUIPaintCanvas: View {
    let operations: [LUIPaintOperation]
    @Environment(\.luiSemanticColors) private var semanticColors

    private func color(_ name: String) -> Color {
        LUIThemeColorResolver.color(name, semanticColors: semanticColors) ?? .clear
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(operations.indices, id: \.self) { index in
                switch operations[index] {
                case let .fillPath(commands, colorName):
                    LUIPaintShape(commands: commands).fill(color(colorName))
                case let .strokePath(commands, colorName, width, cap, join):
                    LUIPaintShape(commands: commands).stroke(
                        color(colorName),
                        style: StrokeStyle(
                            lineWidth: width,
                            lineCap: cap == "round" ? .round : cap == "square" ? .square : .butt,
                            lineJoin: join == "round" ? .round : join == "bevel" ? .bevel : .miter
                        )
                    )
                }
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}
