import Foundation
import Testing

@testable import VisionMCPCore

@Suite("Finder aliases through the tools")
struct AliasTests {

    private let directory = Drawing.temporaryDirectory()

    private func path(_ name: String) -> String { directory.appending(path: name).path }

    private func original(_ name: String) throws -> String {
        try Data("invented".utf8).write(to: directory.appending(path: name))
        return directory.appending(path: name).resolvingSymlinksInPath().path
    }

    private func alias(_ name: String, of original: String) throws -> String {
        let data = try URL(fileURLWithPath: original).bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(data, to: directory.appending(path: name))
        return path(name)
    }

    @Test("The store receives the original of an alias, and the result says so")
    func followsAnAlias() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try original("original.png")
        let shortcut = try alias("shortcut.png", of: image)
        let store = FakeVisionStore()
        let result = await VisionTools(store: store).handle(
            ToolCall(name: ToolCatalog.horizonName, arguments: ["url": .string(shortcut)]))
        #expect(!result.isError, "\(result.text)")
        #expect(store.calls.map { $0.readPaths["url"] } == [[image]])
        #expect(result.text.contains("is a Finder alias of") && result.text.contains("original.png"))
    }

    @Test("An original that is gone or unreadable fails the call, runs nothing and is never named")
    func refusesWithoutNaming() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try original("original.png")
        let shortcut = try alias("shortcut.png", of: image)
        let store = FakeVisionStore()
        let call = ToolCall(name: ToolCatalog.horizonName, arguments: ["url": .string(shortcut)])
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: image)
        let unreadable = await VisionTools(store: store).handle(call)
        #expect(unreadable.isError && unreadable.text.contains("this server cannot read"))
        #expect(!unreadable.text.contains("original.png"))
        try FileManager.default.removeItem(atPath: image)
        let gone = await VisionTools(store: store).handle(call)
        #expect(gone.isError && gone.text.contains("original cannot be found"))
        #expect(!gone.text.contains("original.png"))
        #expect(store.calls.isEmpty)
    }

    @Test("An alias at the output name is not followed, so nothing is written through it")
    func outputAlias() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try original("original.png")
        let other = try original("other.png")
        let shortcut = try alias("shortcut.png", of: other)
        let store = FakeVisionStore()
        let result = await VisionTools(store: store).handle(
            ToolCall(name: ToolCatalog.saliencyName, arguments: ["url": .string(image), "outputURL": .string(shortcut), "request": "attention"]))
        #expect(result.isError && result.text.contains("already exists"), "\(result.text)")
        #expect(store.calls.isEmpty)
    }
}
