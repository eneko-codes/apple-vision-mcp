import Foundation

enum Validation {

    static func object(
        _ arguments: [String: Value]?, schema: Value, context: String? = nil,
        notices: inout [String]
    ) throws -> [String: Value] {
        guard case .object(let definition) = schema,
            case .object(let properties)? = definition["properties"]
        else { return arguments ?? [:] }

        let unknown = (arguments ?? [:]).keys.filter { properties[$0] == nil }.sorted()
        if !unknown.isEmpty {
            throw ToolError.unknownArguments(
                unknown, allowed: Array(properties.keys), in: context)
        }
        let given = (arguments ?? [:]).filter { !$0.value.isNull }
        if case .array(let required)? = definition["required"] {
            for name in required.compactMap(\.stringValue) where given[name] == nil {
                throw ToolError.missingArgument(context.map { "\($0).\(name)" } ?? name)
            }
        }
        var cleaned: [String: Value] = [:]
        for (name, value) in given {
            let path = context.map { "\($0).\(name)" } ?? name
            cleaned[name] = try validate(value, schema: properties[name]!, name: path, notices: &notices)
        }
        return cleaned
    }

    static func validate(_ value: Value, schema: Value, name: String, notices: inout [String]) throws -> Value {
        guard case .object(let definition) = schema, let type = definition["type"]?.stringValue
        else { return value }

        switch type {
        case "integer":
            guard let number = value.intValue, value.doubleValue == Double(number) else {
                throw ToolError.badArgument(name: name, reason: "a whole number was expected")
            }
            guard let low = definition["minimum"]?.intValue, let high = definition["maximum"]?.intValue
            else { return .int(number) }
            return .int(ToolStandard.clamp(number, to: low...high, argument: name, notices: &notices))

        case "number":
            guard let number = value.doubleValue, number.isFinite else {
                throw ToolError.badArgument(name: name, reason: "a number was expected")
            }
            guard let low = definition["minimum"]?.doubleValue, let high = definition["maximum"]?.doubleValue
            else { return .double(number) }
            let used = Swift.min(Swift.max(number, low), high)
            if used != number {
                notices.append(Notice.adjusted(argument: name, asked: number, range: low...high, used: used))
            }
            return .double(used)

        case "boolean":
            guard let flag = value.boolValue else {
                throw ToolError.badArgument(name: name, reason: "true or false was expected")
            }
            return .bool(flag)

        case "string":
            guard let text = value.stringValue else {
                throw ToolError.badArgument(name: name, reason: "text was expected")
            }
            if case .array(let allowed)? = definition["enum"] {
                let names = allowed.compactMap(\.stringValue)
                guard names.contains(text) else {
                    throw ToolError.badArgument(
                        name: name,
                        reason: "'\(ToolStandard.echo(text))' is not one of: " + names.joined(separator: ", "))
                }
            }
            return .string(text)

        case "array":
            guard let items = value.arrayValue else {
                throw ToolError.badArgument(name: name, reason: "an array was expected")
            }
            if let most = definition["maxItems"]?.intValue, items.count > most {
                throw ToolError.badArgument(name: name, reason: "it holds \(items.count) items and at most \(most) are allowed")
            }
            if let fewest = definition["minItems"]?.intValue, items.count < fewest {
                throw ToolError.badArgument(name: name, reason: "it holds \(items.count) items and at least \(fewest) are needed")
            }
            guard let itemSchema = definition["items"] else { return value }
            return .array(
                try items.enumerated().map {
                    try validate($0.element, schema: itemSchema, name: "\(name)[\($0.offset)]", notices: &notices)
                })

        case "object":
            guard let fields = value.objectValue else {
                throw ToolError.badArgument(name: name, reason: "an object was expected")
            }
            return .object(try object(fields, schema: schema, context: name, notices: &notices))

        default:
            return value
        }
    }
}
