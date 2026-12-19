import Foundation
import Synchronization
import Testing

@testable import VisionMCPCore

private func call(_ tool: String, _ arguments: [String: Value]) -> ToolCall {
    ToolCall(name: tool, arguments: arguments)
}

private func tools(_ store: any VisionStore = FakeVisionStore()) -> VisionTools {
    VisionTools(store: store)
}

@Suite("Files and folders")
struct FileTests {

    @Test("A relative path, an empty one and a file:// URL with a space are handled before anything is read")
    func spellings() async {
        let store = FakeVisionStore()
        let relative = await tools(store).handle(call(ToolCatalog.horizonName, ["url": "images/a.png"]))
        #expect(relative.isError && relative.text.contains("is not absolute"))
        let empty = await tools(store).handle(call(ToolCatalog.horizonName, ["url": "  "]))
        #expect(empty.isError && empty.text.contains("it is empty"))
        #expect(store.calls.isEmpty)
        _ = await tools(store).handle(call(ToolCatalog.horizonName, ["url": "file:///invented/my%20images/a.png"]))
        _ = await tools(store).handle(call(ToolCatalog.horizonName, ["url": "/invented/images/../other/b.png"]))
        #expect(store.calls.map { $0.readPaths["url"] } == [["/invented/my images/a.png"], ["/invented/other/b.png"]])
    }

    @Test("A tilde is the home folder of this account")
    func tilde() async {
        let store = FakeVisionStore()
        _ = await tools(store).handle(call(ToolCatalog.horizonName, ["url": "~/Downloads/a.png"]))
        #expect(store.calls.first?.readPaths["url"] == [UserHome.path + "/Downloads/a.png"])
    }

    private func directoryWithImage() throws -> (directory: URL, image: String) {
        let directory = Drawing.temporaryDirectory()
        let image = directory.appending(path: "source.png")
        try Data("not really an image".utf8).write(to: image)
        return (directory, image.path)
    }

    @Test("An output that is the source, a link to it or another name of it is refused and nothing is run")
    func outputIsTheSource() async throws {
        let (directory, image) = try directoryWithImage()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createSymbolicLink(
            at: directory.appending(path: "soft.png"), withDestinationURL: URL(fileURLWithPath: image))
        try FileManager.default.linkItem(at: URL(fileURLWithPath: image), to: directory.appending(path: "hard.png"))
        for output in [image, directory.appending(path: "soft.png").path, directory.appending(path: "hard.png").path] {
            let store = FakeVisionStore()
            let result = await tools(store).handle(
                call(ToolCatalog.saliencyName, ["url": .string(image), "outputURL": .string(output)]))
            #expect(result.isError && result.text.contains("is a file this call reads"), "\(output)")
            #expect(result.failure == "ToolError.outputIsSource")
            #expect(store.calls.isEmpty)
        }
    }

    @Test("An output that exists, even as a dangling link, is refused and the file is untouched")
    func outputExists() async throws {
        let (directory, image) = try directoryWithImage()
        defer { try? FileManager.default.removeItem(at: directory) }
        let taken = directory.appending(path: "taken.png")
        try Data("mine".utf8).write(to: taken)
        let dangling = directory.appending(path: "dangling.png")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: directory.appending(path: "nowhere.png"))
        for output in [taken, dangling] {
            let store = FakeVisionStore()
            let result = await tools(store).handle(
                call(ToolCatalog.saliencyName, ["url": .string(image), "outputURL": .string(output.path)]))
            #expect(result.isError && result.text.contains("already exists"))
            #expect(result.failure == "ToolError.outputExists")
            #expect(store.calls.isEmpty)
        }
        #expect(try String(contentsOf: taken, encoding: .utf8) == "mine")
    }

    @Test("A new file is created once, with exactly the bytes given, and never over an existing one")
    func createNew() throws {
        let directory = Drawing.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appending(path: "new.png").path
        try FileAccess.createNew(path, contents: Data([1, 2, 3]))
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == Data([1, 2, 3]))
        #expect(throws: ToolError.outputExists(path: path)) { try FileAccess.createNew(path, contents: Data([9])) }
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == Data([1, 2, 3]))
    }

    @Test("What is not a regular file is refused and named, before Vision runs")
    func notARegularFile() async throws {
        let directory = Drawing.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pipe = directory.appending(path: "pipe.png").path
        #expect(mkfifo(pipe, 0o600) == 0)
        for (path, found) in [(directory.path, "a folder"), (pipe, "a pipe")] {
            let result = await tools(SystemVisionStore()).handle(call(ToolCatalog.horizonName, ["url": .string(path)]))
            #expect(result.isError && result.text.contains("is \(found), and a regular file was expected"), "\(path)")
            #expect(result.failure == "ToolError.notARegularFile")
        }
        let file = directory.appending(path: "plain.png")
        try Data().write(to: file)
        let result = await tools(SystemVisionStore()).handle(
            call(ToolCatalog.coreMLName, ["url": .string(file.path), "model": .string(file.path)]))
        #expect(result.isError && result.text.contains(".mlmodelc"))
        let notFolder = directory.appending(path: "model.mlmodelc")
        try Data().write(to: notFolder)
        let model = await tools(SystemVisionStore()).handle(
            call(ToolCatalog.coreMLName, ["url": .string(file.path), "model": .string(notFolder.path)]))
        #expect(model.isError && model.text.contains("is a regular file, and a folder was expected"))
    }

    @Test("A file the account may not read is an ordinary permission error, not a sandbox refusal")
    func ordinaryPermission() async throws {
        let directory = Drawing.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "locked.png")
        try Data("x".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let result = await tools(SystemVisionStore()).handle(call(ToolCatalog.horizonName, ["url": .string(file.path)]))
        #expect(result.isError && result.text.contains("own permissions"))
        #expect(!result.text.contains("Files & Folders"))
        #expect(result.failure == "ToolError.filePermissionRefused")
    }

    @Test("EPERM is macOS and EACCES is the file's own permissions")
    func errnoMeaning() {
        #expect(FileAccess.failure(errno: EPERM, path: "/p", writing: false) == .macOSRefused(path: "/p", writing: false))
        #expect(FileAccess.failure(errno: EACCES, path: "/p", writing: true) == .filePermissionRefused(path: "/p", writing: true))
        #expect(FileAccess.failure(errno: ENOENT, path: "/p", writing: false) == .notFound(path: "/p"))
        #expect(FileAccess.failure(errno: EEXIST, path: "/p", writing: true) == .outputExists(path: "/p"))
        if case .accessFailed(let path, let detail) = FileAccess.failure(errno: EIO, path: "/p", writing: false) {
            #expect(path == "/p" && !detail.isEmpty)
        } else {
            Issue.record("EIO should be reported with its description")
        }
    }

    @Test("A macOS refusal says which folders can be reached and what to do, by where the path is")
    func refusalTexts() {
        let home = "/Users/user"
        let outside = ToolError.macOSRefusal(path: "/Users/user/Pictures/a.png", writing: false, home: home)
        #expect(outside.contains("outside the folders this server can reach"))
        #expect(
            outside.contains(
                "read ~/Desktop, ~/Documents, ~/Code and ~/Downloads, and create new files only in ~/Downloads"))
        let privacy = ToolError.macOSRefusal(path: "/Users/user/Desktop/a.png", writing: false, home: home)
        #expect(privacy.contains("Privacy & Security → Files & Folders → apple-vision-mcp") && privacy.contains("turn on Desktop"))
        let readOnly = ToolError.macOSRefusal(path: "/Users/user/Documents/out.png", writing: true, home: home)
        #expect(readOnly.contains("which this server can only read") && readOnly.contains("~/Downloads"))
        let code = ToolError.macOSRefusal(path: "/Users/user/Code/a.png", writing: false, home: home)
        #expect(!code.contains("Files & Folders") && code.contains("system flag"))
        let download = ToolError.macOSRefusal(path: "/Users/user/Downloads/out.png", writing: true, home: home)
        #expect(download.contains("turn on Downloads"))
        let elsewhere = ToolError.macOSRefusal(path: "/Users/user/Elsewhere/out.png", writing: true, home: home)
        #expect(elsewhere.contains("Pass an outputURL inside ~/Downloads."))
        #expect([outside, privacy, readOnly, code, download, elsewhere].allSatisfy { $0.count <= ToolStandard.longestError })
    }

    @Test("Status names the fixed folders without a root list to configure")
    func status() async throws {
        let result = await tools().handle(call(ToolCatalog.statusName, [:]))
        #expect(!result.isError && result.objects.isEmpty)
        let body = try #require(try JSONDecoder().decode(Value.self, from: Data(result.text.utf8)).objectValue)
        let folders = try #require(body["folders"]?.arrayValue).compactMap(\.objectValue)
        #expect(folders.map { $0["name"]?.stringValue } == ["Desktop", "Documents", "Code", "Downloads"])
        #expect(folders.map { $0["access"]?.stringValue } == ["read only", "read only", "read only", "read and create new files"])
        #expect(folders.map { $0["path"]?.stringValue } == Folders.reachable().map(\.path))
        #expect(body["segmentationAssets"] == "notReady")
    }
}

@Suite("Arguments")
struct ArgumentTests {

    private func run(_ tool: String, _ arguments: [String: Value], outcome: VisionOutcome = VisionOutcome())
        async -> (ToolOutput, FakeVisionStore)
    {
        let store = FakeVisionStore(outcome: outcome)
        let output = await tools(store).handle(call(tool, arguments))
        return (output, store)
    }

    @Test("An argument the tool does not list is refused with the allowed names")
    func unknown() async {
        let (output, store) = await run(ToolCatalog.horizonName, ["url": "/invented/images/a.png", "path": "x"])
        #expect(output.isError && output.text.contains("Not an argument: 'path'") && output.text.contains("url"))
        #expect(store.calls.isEmpty)
    }

    @Test("The old folder settings are not arguments any more")
    func removedArguments() async {
        let (output, _) = await run(ToolCatalog.statusName, ["limit": 5])
        #expect(output.isError && output.text.contains("Not an argument: 'limit'"))
    }

    @Test("A missing url, a wrong type and a value outside an enumeration are refused")
    func invalid() async {
        let missing = await run(ToolCatalog.horizonName, [:]).0
        #expect(missing.text.contains("Missing required argument 'url'"))
        let wrong = await run(ToolCatalog.recognizeTextName, ["url": "/invented/images/a.png", "usesLanguageCorrection": "yes"]).0
        #expect(wrong.text.contains("true or false was expected"))
        let level = await run(ToolCatalog.recognizeTextName, ["url": "/invented/images/a.png", "recognitionLevel": "slow"]).0
        #expect(level.text.contains("accurate, fast"))
        let orientation = await run(ToolCatalog.horizonName, ["url": "/invented/images/a.png", "orientation": "sideways"]).0
        #expect(orientation.isError)
    }

    @Test("A quantity outside its range is moved and the result says so")
    func clamped() async {
        let (output, store) = await run(
            ToolCatalog.recognizeTextName, ["url": "/invented/images/a.png", "limit": 5000])
        #expect(output.text.contains("limit=5000 is outside 1–100; 100 was used."))
        #expect(store.calls.first?.rowBudget == 101)
    }

    @Test("Nested objects are validated and an unknown nested member is refused")
    func nested() async {
        let output = await run(
            ToolCatalog.recognizeDocumentsName,
            ["url": "/invented/images/a.png", "textRecognitionOptions": ["maximumCandidateCount": 99, "speed": 1]]).0
        #expect(output.isError && output.text.contains("in textRecognitionOptions"))
    }

    @Test("A face request is refused by the video tool")
    func faceInVideo() async {
        for request in ["detectFaceRectangles", "faceLandmarks"] {
            let (output, store) = await run(
                ToolCatalog.videoName, ["url": "/invented/images/a.mov", "request": .string(request)])
            #expect(output.isError && output.text.contains("vision_detect_faces"))
            #expect(store.calls.isEmpty)
        }
    }

    @Test("An unlisted argument is refused even when its value is null")
    func nullUnknown() async {
        let (output, _) = await run(ToolCatalog.horizonName, ["url": "/invented/images/a.png", "old": .null])
        #expect(output.isError && output.text.contains("Not an argument: 'old'"))
    }

    @Test("limit and offset are moved at each edge and the notice names the value used")
    func pagingEdges() async {
        for (asked, used) in [(0, 1), (1, 1), (100, 100), (101, 100)] {
            let (output, store) = await run(
                ToolCatalog.recognizeTextName, ["url": "/invented/images/a.png", "limit": .int(asked)])
            #expect(store.calls.first?.rowBudget == used + 1)
            #expect(output.text.contains("limit=\(asked) is outside 1–100; \(used) was used.") == (asked != used))
        }
        let (past, _) = await run(
            ToolCatalog.recognizeTextName, ["url": "/invented/images/a.png", "offset": 20_000_000])
        #expect(past.text.contains("offset=20000000 is outside 0–10000000; 10000000 was used."))
    }

    @Test("An instance index is refused by the store, not moved into a range")
    func instanceIsAnIdentifier() async {
        let (_, store) = await run(
            ToolCatalog.maskName, ["url": "/invented/images/a.png", "instances": [5000]])
        #expect(store.calls.first?.arguments["instances"] == .array([.int(5000)]))
    }

    @Test("The tool's own bounds hold at the edges")
    func bounds() async {
        let (low, _) = await run(ToolCatalog.videoName, ["url": "/invented/images/a.mov", "request": "detectTrajectories", "trajectoryLength": 2])
        #expect(low.text.contains("trajectoryLength=2 is outside 5–1000; 5 was used."))
        let (many, _) = await run(
            ToolCatalog.segmentObjectName,
            [
                "url": "/invented/images/a.png", "seedPoint": ["x": 0.5, "y": 0.5],
                "includedPoints": .array(Array(repeating: ["x": 0.1, "y": 0.1], count: 14)),
            ])
        #expect(many.isError && many.text.contains("at most 13"))
    }
}

@Suite("Results")
struct ResultTests {

    private func rows(_ count: Int) -> VisionOutcome {
        VisionOutcome(rowsName: "lines", rows: (0..<count).map { ["index": .int($0)] })
    }

    private func page(_ arguments: [String: Value], count: Int, complete: Bool = true) async -> ToolOutput {
        var outcome = rows(count)
        outcome.complete = complete
        return await tools(FakeVisionStore(outcome: outcome))
            .handle(call(ToolCatalog.recognizeTextName, arguments.merging(["url": "/invented/images/a.png"]) { $1 }))
    }

    @Test("The first page says how many rows exist and the offset of the next, and the second starts there")
    func paging() async {
        let first = await page(["limit": 10], count: 25)
        #expect(first.text.hasPrefix("Showing 1–10 of 25 lines. Pass offset=10 for the next page."))
        let second = await page(["limit": 10, "offset": 10], count: 25)
        #expect(second.text.contains("Showing 11–20 of 25 lines. Pass offset=20 for the next page."))
        #expect(second.text.contains("\"index\":10") && !second.text.contains("\"index\":9,"))
        let last = await page(["limit": 10, "offset": 20], count: 25)
        #expect(last.text.contains("Showing 21–25 of 25 lines. That is all."))
    }

    @Test("A result that holds everything carries no notice, and an empty one says what that does not prove")
    func whole() async {
        let all = await page([:], count: 3)
        #expect(all.text.hasPrefix("{"))
        let none = await page([:], count: 0)
        #expect(none.text.contains("not proof that none are in it"))
    }

    @Test("When the store stopped early the total is unknown and the notice says more exist")
    func unknownTotal() async {
        let output = await page(["limit": 5], count: 6, complete: false)
        #expect(output.text.contains("Showing 1–5 lines; more exist. Pass offset=5 for the next page."))
    }

    @Test("A partial video analysis says so")
    func partial() async {
        var outcome = rows(4)
        outcome.complete = false
        outcome.partialAfter = 4
        let output = await tools(FakeVisionStore(outcome: outcome))
            .handle(call(ToolCatalog.videoName, ["url": "/invented/images/a.mov", "request": "detectBarcodes"]))
        #expect(output.text.contains("Partial: the time limit was reached after 4 lines. Narrow by timeRange."))
    }

    @Test("Rows wider than a result are halved until they fit, and the notice stays true")
    func fitting() async {
        let wide = (0..<50).map { _ in Value.object(["text": .string(String(repeating: "x", count: 5_000))]) }
        let output = await tools(FakeVisionStore(outcome: VisionOutcome(rowsName: "lines", rows: wide)))
            .handle(call(ToolCatalog.recognizeTextName, ["url": "/invented/images/a.png", "limit": 50]))
        #expect(output.text.utf16.count <= ToolStandard.longestResult)
        #expect(output.text.contains("of 50 lines"))
    }

    @Test("Rows too wide to share a result are each reachable by the offset the notice gives")
    func wideRowsStayReachable() async {
        let wide = (0..<6).map { index in
            Value.object(["index": .int(index), "text": .string(String(repeating: "x", count: 15_000))])
        }
        let handler = tools(FakeVisionStore(outcome: VisionOutcome(rowsName: "lines", rows: wide)))
        var seen: [Int] = []
        var offset = 0
        while offset < wide.count {
            let output = await handler.handle(
                call(ToolCatalog.recognizeTextName, ["url": "/invented/images/a.png", "limit": 50, "offset": .int(offset)]))
            #expect(output.text.utf16.count <= ToolStandard.longestResult)
            let shown = (0..<wide.count).filter { output.text.contains("\"index\":\($0),") || output.text.contains("\"index\":\($0)}") }
            #expect(!shown.isEmpty)
            if shown.isEmpty { break }
            seen += shown
            offset += shown.count
            if offset < wide.count { #expect(output.text.contains("Pass offset=\(offset) for the next page.")) }
        }
        #expect(seen == Array(0..<wide.count))
    }

    @Test("A failure inside Vision tells the caller to try the same call again, and names its kind without the text")
    func visionFailureAdvisesRetry() async {
        let failing = FailingVisionStore(
            error: NSError(domain: "com.apple.vis", code: 9, userInfo: [NSLocalizedDescriptionKey: "e5rt: could not create the execution stream"]))
        let output = await tools(failing).handle(call(ToolCatalog.recognizeTextName, ["url": "/invented/images/a.png"]))
        #expect(output.isError)
        #expect(output.text.contains("e5rt"))
        #expect(output.text.contains("Try the same call again."))
        #expect(output.failure == "ToolError.visionRequestFailed")
    }

    @Test("A call past the time limit is abandoned with an error that says whether a file may exist")
    func timeout() async {
        let gate = Gate()
        let handler = VisionTools(store: HeldVisionStore(gate: gate), timeout: .milliseconds(50))
        let read = await handler.handle(call(ToolCatalog.horizonName, ["url": "/invented/images/a.png"]))
        #expect(read.isError && read.text.contains("This call writes nothing."))
        #expect(read.failure == "ToolError.timedOut")
        let write = await handler.handle(
            call(ToolCatalog.saliencyName, ["url": "/invented/images/a.png", "outputURL": "/invented/out/m.png"]))
        #expect(write.text.contains("A file may still have been written"))
        await gate.open()
    }

    @Test("A cut-short video analysis with no rows yet does not claim to be complete")
    func partialEmpty() async {
        var outcome = VisionOutcome(rowsName: "results", rows: [])
        outcome.complete = false
        outcome.partialAfter = 0
        let output = await tools(FakeVisionStore(outcome: outcome))
            .handle(call(ToolCatalog.videoName, ["url": "/invented/images/a.mov", "request": "recognizeText"]))
        #expect(output.text.contains("Partial:") && !output.text.contains("That is all"))
        #expect(!output.text.contains("not proof"))
    }
}

@Suite("Objects and the log")
struct ObjectTests {

    @Test("A read names the image beside its path, and a status or a list of values names none")
    func readObjects() async {
        let output = await tools().handle(call(ToolCatalog.horizonName, ["url": "/invented/images/a.png"]))
        #expect(output.objects == [TouchedObject(name: "a.png", identifier: "/invented/images/a.png")])
        #expect(output.count == 1)
        let status = await tools().handle(call(ToolCatalog.statusName, [:]))
        #expect(status.objects.isEmpty && status.count == 0)
    }

    @Test("Every image a call reads is named, in the order of its arguments' names")
    func severalObjects() async {
        let registered = await tools().handle(
            call(ToolCatalog.registerImagesName, ["sourceURL": "/invented/a.png", "targetURL": "/invented/b.png"]))
        #expect(registered.objects.map(\.name) == ["a.png", "b.png"])
        let compared = await tools().handle(
            call(ToolCatalog.featurePrintDistanceName, ["url": "/invented/a.png", "urls": ["/invented/b.png", "/invented/c.png"]]))
        #expect(compared.objects.map(\.name) == ["a.png", "b.png", "c.png"])
        #expect(compared.count == 3)
    }

    @Test("A file the call created is named with the ones it read")
    func writtenObjects() async {
        let outcome = VisionOutcome(header: ["heatMap": ["width": 4, "outputURL": "/invented/Downloads/heat.png"]])
        let output = await tools(FakeVisionStore(outcome: outcome)).handle(
            call(ToolCatalog.saliencyName, ["url": "/invented/images/a.png", "outputURL": "/invented/Downloads/heat.png"]))
        #expect(output.objects.map(\.name) == ["a.png", "heat.png"])
        #expect(output.objects.last?.identifier == "/invented/Downloads/heat.png")
        let nothing = VisionOutcome(header: ["heatMap": ["width": 4, "outputURL": .null]])
        let unwritten = await tools(FakeVisionStore(outcome: nothing)).handle(
            call(ToolCatalog.saliencyName, ["url": "/invented/images/a.png"]))
        #expect(unwritten.objects.map(\.name) == ["a.png"])
    }

    @Test("A failure carries its kind and no objects")
    func failureKind() async {
        let output = await tools().handle(call(ToolCatalog.horizonName, ["url": "/invented/images/a.png", "path": "x"]))
        #expect(output.failure == "ToolError.unknownArguments")
        #expect(output.objects.isEmpty && output.count == 0)
    }

    @Test("A call refused before anything is read leaves a line with the tool and the kind, and no argument")
    func logLine() async throws {
        let lines = Mutex<[String]>([])
        let handler = VisionMCPServer.handler(tools: tools(), log: { line in lines.withLock { $0.append(line) } })
        let reply = await handler.respond(
            to: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"vision_detect_horizon","arguments":{"url":"/invented/private-name.png","bogus":1}}}"#)
        #expect(try #require(reply).contains("\"isError\":true"))
        let written = lines.withLock { $0 }
        #expect(written.count == 1)
        let line = try #require(written.first)
        #expect(line.contains("\"tool\":\"vision_detect_horizon\"") && line.contains("\"effect\":\"read\""))
        #expect(line.contains("\"outcome\":\"failed\"") && line.contains("\"error\":\"ToolError.unknownArguments\""))
        #expect(!line.contains("private-name") && !line.contains("bogus"))
    }

    @Test("A failure after the path is known names the file, and a timeout does too")
    func failureNamesTheFile() async {
        let failing = FailingVisionStore(error: ToolError.macOSRefused(path: "/invented/images/a.png", writing: false))
        let output = await tools(failing).handle(call(ToolCatalog.horizonName, ["url": "/invented/images/a.png"]))
        #expect(output.isError && output.objects == [TouchedObject(name: "a.png", identifier: "/invented/images/a.png")])
        let gate = Gate()
        let held = await VisionTools(store: HeldVisionStore(gate: gate), timeout: .milliseconds(50))
            .handle(call(ToolCatalog.horizonName, ["url": "/invented/images/b.png"]))
        #expect(held.failure == "ToolError.timedOut" && held.objects.map(\.name) == ["b.png"])
        await gate.open()
    }

    @Test("Numbers are rounded to four decimals, pixels to one, and corners come only on request")
    func shaping() async throws {
        let row: Value = [
            "boundingBox": ["x": 0.123456789012345678, "width": 1.0], "corners": ["topLeft": ["x": 0.5, "y": 0.5]],
            "dx": 12.3456, "size": ["width": 100.55, "height": 7.0], "confidence": 0.99999,
        ]
        let store = FakeVisionStore(outcome: VisionOutcome(rowsName: "lines", rows: [row]))
        let plain = await tools(store).handle(call(ToolCatalog.recognizeTextName, ["url": "/invented/a.png"]))
        #expect(plain.text.contains("\"x\":0.1235") && plain.text.contains("\"dx\":12.3") && plain.text.contains("\"width\":100.6"))
        #expect(!plain.text.contains("corners") && plain.text.contains("\"confidence\":1"))
        let full = await tools(store).handle(
            call(ToolCatalog.recognizeTextName, ["url": "/invented/a.png", "includeCorners": true]))
        #expect(full.text.contains("corners"))
    }
}
