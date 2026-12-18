import Foundation
import Testing

@testable import VisionMCPCore

@Suite("Version and manifest agreement")
struct VersionTests {

    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "extension/manifest.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func infoPlist() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "Resources/Info.plist"))
        return try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test("The manifest, the server constant and Info.plist carry the same version, 1.0.0")
    func versionsAgree() throws {
        #expect(VisionMCPServer.version == "1.0.0")
        #expect(try manifest()["version"] as? String == VisionMCPServer.version)
        #expect(try infoPlist()["CFBundleShortVersionString"] as? String == VisionMCPServer.version)
    }

    @Test("The manifest lists exactly the tools the server offers")
    func manifestListsEveryTool() throws {
        let listed = try #require(try manifest()["tools"] as? [[String: Any]])
        #expect(listed.compactMap { $0["name"] as? String } == ToolCatalog.all().map(\.name))
        for tool in listed { #expect((tool["description"] as? String)?.isEmpty == false) }
    }

    @Test("The manifest states the time limits the server enforces")
    func manifestStatesTheLimits() throws {
        let description = try #require(try manifest()["long_description"] as? String)
        #expect(description.contains("after \(ToolCatalog.timeout.components.seconds) seconds"))
        #expect(description.contains("\(ToolCatalog.analysisBudget.components.seconds) seconds"))
    }

    @Test("The bundle identifier matches the one pack.sh signs with")
    func bundleIdentifierIsPinned() throws {
        let plist = try infoPlist()
        #expect(plist["CFBundleIdentifier"] as? String == "codes.eneko.\(VisionMCPServer.name)")
        let script = try String(
            contentsOf: Self.repositoryRoot.appending(path: "scripts/pack.sh"), encoding: .utf8)
        #expect(script.contains("--identifier \"codes.eneko.$NAME\""))
        #expect(script.contains("NAME=\"\(VisionMCPServer.name)\""))
    }
}
