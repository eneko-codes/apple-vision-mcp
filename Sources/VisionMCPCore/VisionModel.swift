import Foundation

public struct VisionCall: Sendable {
    public let tool: String
    public let arguments: [String: Value]
    public let readPaths: [String: [String]]
    public let writePaths: [String: String]
    public let rowBudget: Int
    public let deadline: ContinuousClock.Instant

    public init(
        tool: String, arguments: [String: Value], readPaths: [String: [String]] = [:],
        writePaths: [String: String] = [:], rowBudget: Int = Int.max,
        deadline: ContinuousClock.Instant = .now + .seconds(150)
    ) {
        self.tool = tool
        self.arguments = arguments
        self.readPaths = readPaths
        self.writePaths = writePaths
        self.rowBudget = rowBudget
        self.deadline = deadline
    }

    var readObjects: [TouchedObject] {
        readPaths.sorted { $0.key < $1.key }.flatMap { $0.value }.map(FilePath.object)
    }
}

public struct VisionOutcome: Sendable, Equatable {
    public var header: [String: Value]
    public var rowsName: String?
    public var rows: [Value]
    public var complete: Bool
    public var partialAfter: Int?
    public var notices: [String]

    public init(
        header: [String: Value] = [:], rowsName: String? = nil, rows: [Value] = [],
        complete: Bool = true, partialAfter: Int? = nil, notices: [String] = []
    ) {
        self.header = header
        self.rowsName = rowsName
        self.rows = rows
        self.complete = complete
        self.partialAfter = partialAfter
        self.notices = notices
    }

    var writtenObjects: [TouchedObject] {
        var paths: [String] = []
        func collect(_ value: Value) {
            switch value {
            case .object(let fields):
                for (name, member) in fields.sorted(by: { $0.key < $1.key }) {
                    if name == "outputURL", let path = member.stringValue { paths.append(path) } else { collect(member) }
                }
            case .array(let items): items.forEach(collect)
            default: break
            }
        }
        collect(.object(header))
        rows.forEach(collect)
        return paths.map(FilePath.object)
    }

    static let normalizedDecimals = 4
    static let pixelDecimals = 1
    static let pixelKeys: Set<String> = ["dx", "dy"]

    func shaped(includeCorners: Bool) -> VisionOutcome {
        var shaped = self
        shaped.header = header.mapValues { Self.shape($0, key: "", includeCorners: includeCorners) }
        shaped.rows = rows.map { Self.shape($0, key: "", includeCorners: includeCorners) }
        return shaped
    }

    private static func round(_ number: Double, decimals: Int) -> Double {
        let scale = pow(10.0, Double(decimals))
        let rounded = (number * scale).rounded() / scale
        return rounded == 0 ? 0 : rounded
    }

    private static func shape(_ value: Value, key: String, includeCorners: Bool, inSize: Bool = false) -> Value {
        switch value {
        case .double(let number):
            let pixels = pixelKeys.contains(key) || inSize
            return .double(round(number, decimals: pixels ? pixelDecimals : normalizedDecimals))
        case .array(let items):
            return .array(items.map { shape($0, key: key, includeCorners: includeCorners, inSize: inSize) })
        case .object(let fields):
            return .object(
                fields.filter { includeCorners || $0.key != "corners" }.reduce(into: [:]) { result, field in
                    result[field.key] = shape(
                        field.value, key: field.key, includeCorners: includeCorners, inSize: field.key == "size" || inSize)
                })
        default:
            return value
        }
    }
}
