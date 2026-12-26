import Foundation

public struct VisionTools: ToolHandler {
    private let store: any VisionStore
    private let timeout: Duration
    private let analysisBudget: Duration
    private let tools: [String: Tool]

    public init(
        store: any VisionStore, timeout: Duration = ToolCatalog.timeout,
        analysisBudget: Duration = ToolCatalog.analysisBudget
    ) {
        self.store = store
        self.timeout = timeout
        self.analysisBudget = analysisBudget
        self.tools = Dictionary(uniqueKeysWithValues: ToolCatalog.all().map { ($0.name, $0) })
    }

    private struct Rendered: Sendable {
        let text: String
        let objects: [TouchedObject]
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let trail = FinderAlias.Trail()
        let outcome = await FinderAlias.$trail.withValue(trail) {
            await ToolStandard.$noticesAddedLater.withValue({ trail.notices }) {
                await Deadline.run(within: timeout) {
                    do {
                        return Result<Rendered, any Error>.success(try await run(parameters))
                    } catch {
                        return .failure(error)
                    }
                }
            }
        }
        switch outcome {
        case .success(let rendered)?:
            return ToolOutput(text: ToolStandard.withNotices(trail.notices, rendered.text), objects: rendered.objects)
        case .failure(let error)?:
            let known = error as? KnownObjects
            return failure(
                known?.error ?? error, tool: parameters.name, since: started, objects: known?.objects ?? [],
                notices: trail.notices)
        case nil:
            let writes = tools[parameters.name]?.annotations.readOnlyHint == false
            return failure(
                ToolError.timedOut(seconds: Int(timeout.components.seconds), writes: writes),
                tool: parameters.name, since: started, objects: (try? knownObjects(of: parameters)) ?? [],
                notices: trail.notices)
        }
    }

    private struct KnownObjects: Error {
        let error: any Error
        let objects: [TouchedObject]
    }

    private func knownObjects(of parameters: ToolCall) throws -> [TouchedObject] {
        var objects: [TouchedObject] = []
        for (name, kind) in (ToolCatalog.pathArguments[parameters.name] ?? [:]).sorted(by: { $0.key < $1.key }) {
            let texts: [String]
            switch (kind, parameters.arguments?[name]) {
            case (.readList, .array(let items)?): texts = items.compactMap(\.stringValue)
            case (_, .string(let text)?): texts = [text]
            default: texts = []
            }
            objects += try texts.map { FilePath.object(try FilePath.resolve($0, argument: name)) }
        }
        return objects
    }

    private func failure(
        _ error: any Error, tool: String, since started: ContinuousClock.Instant, objects: [TouchedObject],
        notices: [String]
    ) -> ToolOutput {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let reported = error as? ToolError ?? ToolError.visionRequestFailed(String(describing: error))
        return ToolOutput(failure: Diagnostics.kind(of: reported), text: ToolStandard.withNotices(notices, reported.message),
            objects: objects)
    }

    private func run(_ parameters: ToolCall) async throws -> Rendered {
        guard let tool = tools[parameters.name] else { throw ToolError.unknownTool(parameters.name) }
        if parameters.name == ToolCatalog.videoName {
            try Self.refuseFaceRequests(parameters.arguments)
        }
        var notices: [String] = []
        let arguments = try Validation.object(
            parameters.arguments, schema: tool.inputSchema, notices: &notices)

        if parameters.name == ToolCatalog.statusName {
            return Rendered(text: await status(notices: notices), objects: [])
        }

        let objects = (try? knownObjects(of: ToolCall(name: parameters.name, arguments: arguments))) ?? []
        do {
            return try await perform(parameters.name, arguments, notices: notices)
        } catch {
            throw KnownObjects(error: error, objects: objects)
        }
    }

    private func perform(_ name: String, _ arguments: [String: Value], notices: [String]) async throws -> Rendered {
        let parameters = ToolCall(name: name, arguments: arguments)
        var readPaths: [String: [String]] = [:]
        var writePaths: [String: String] = [:]
        for (name, kind) in ToolCatalog.pathArguments[parameters.name] ?? [:] {
            switch kind {
            case .read:
                if let text = arguments[name]?.stringValue {
                    readPaths[name] = [try FilePath.followingAliases(text, argument: name)]
                }
            case .readList:
                if let items = arguments[name]?.arrayValue {
                    readPaths[name] = try items.compactMap(\.stringValue).map {
                        try FilePath.followingAliases($0, argument: name)
                    }
                }
            case .write:
                if let text = arguments[name]?.stringValue {
                    writePaths[name] = try FilePath.followingAliases(text, argument: name, includingLast: false)
                }
            }
        }
        for output in writePaths.values {
            try FileAccess.requireNewOutput(output, sources: readPaths.values.flatMap { $0 })
        }

        let limit = arguments["limit"]?.intValue ?? ToolCatalog.limit(for: parameters.name)
        let offset = arguments["offset"]?.intValue ?? 0
        let call = VisionCall(
            tool: parameters.name, arguments: arguments, readPaths: readPaths,
            writePaths: writePaths, rowBudget: offset + limit + 1,
            deadline: .now + analysisBudget)
        let outcome = try await store.perform(call).shaped(includeCorners: arguments["includeCorners"]?.boolValue ?? false)
        return Rendered(
            text: render(outcome, limit: limit, offset: offset, notices: notices),
            objects: call.readObjects + outcome.writtenObjects)
    }

    static func refuseFaceRequests(_ arguments: [String: Value]?) throws {
        guard let request = arguments?["request"]?.stringValue,
            request.lowercased().contains("face")
        else { return }
        throw ToolError.badArgument(
            name: "request",
            reason:
                "face requests are not run here, so that vision_detect_faces stays the one switch for faces")
    }

    private func render(_ outcome: VisionOutcome, limit: Int, offset: Int, notices: [String]) -> String {
        guard let rowsName = outcome.rowsName else {
            return ToolStandard.withNotices(
                notices + outcome.notices, Format.json(.object(outcome.header)))
        }
        let total = outcome.complete ? outcome.rows.count : nil
        return ToolStandard.fitting(limit) { size in
            let shown = Array(outcome.rows.dropFirst(offset).prefix(size))
            var found = notices + outcome.notices
            if let partial = outcome.partialAfter {
                found.append(Notice.partial(after: partial, things: rowsName, narrowBy: "timeRange"))
            }
            let cutShort = outcome.partialAfter != nil
            if !(cutShort && shown.isEmpty) {
                if let position = Notice.page(offset: offset, count: shown.count, total: total, things: rowsName) {
                    found.append(position)
                } else if shown.isEmpty {
                    found.append(
                        "Vision returned no \(rowsName). That is its reading of the image, not proof that none are in it.")
                }
            }
            var fields = outcome.header
            fields[rowsName] = .array(shown)
            return ToolStandard.withNotices(found, Format.json(.object(fields)))
        }
    }

    private func status(notices: [String]) async -> String {
        let folders = Folders.reachable().map { folder -> Value in
            ["name": .string(folder.name), "path": .string(folder.path), "access": .string(folder.access)]
        }
        let body: Value = [
            "binary": .string(Self.binaryPath),
            "folders": .array(folders),
            "segmentationAssets": .string(await store.assetStatus()),
        ]
        return ToolStandard.withNotices(notices, Format.json(body))
    }

    static var binaryPath: String {
        Bundle.main.executableURL?.standardizedFileURL.path ?? "(unknown)"
    }
}
