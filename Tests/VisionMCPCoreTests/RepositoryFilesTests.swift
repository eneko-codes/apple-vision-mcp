import Foundation
import Testing

@testable import VisionMCPCore

@Suite("What the repository's files grant and say")
struct RepositoryFilesTests {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private func property(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.root.appending(path: path))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test("The entitlements hold the sandbox, the folders the person chooses, the log folder and nothing else")
    func entitlements() throws {
        let entitlements = try property("Resources/entitlements.plist")
        #expect(
            Set(entitlements.keys) == [
                "com.apple.security.app-sandbox",
                "com.apple.security.files.user-selected.read-write",
                "com.apple.security.files.bookmarks.app-scope",
                "com.apple.security.temporary-exception.files.home-relative-path.read-write",
            ])
        #expect(entitlements["com.apple.security.app-sandbox"] as? Bool == true)
        #expect(
            entitlements["com.apple.security.temporary-exception.files.home-relative-path.read-write"] as? [String]
                == ["/Library/Logs/codes.eneko.mcp/"])
    }

    @Test("The manifest has no folder setting and passes the program no arguments")
    func manifestHasNoFolderSettings() throws {
        let data = try Data(contentsOf: Self.root.appending(path: "extension/manifest.json"))
        let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(manifest["user_config"] == nil)
        let server = try #require(manifest["server"] as? [String: Any])
        let configuration = try #require(server["mcp_config"] as? [String: Any])
        #expect(configuration["args"] == nil)
    }

    private func files(under folder: String, extensions: Set<String>) -> [URL] {
        let enumerator = FileManager.default.enumerator(at: Self.root.appending(path: folder), includingPropertiesForKeys: nil)
        return (enumerator?.allObjects as? [URL] ?? []).filter { extensions.contains($0.pathExtension) }
    }

    @Test("Nothing in the code, scripts or texts of the repository names a folder list or a root")
    func noRoots() throws {
        let sources =
            files(under: "Sources", extensions: ["swift"]) + files(under: "scripts", extensions: ["sh"])
            + [Self.root.appending(path: "README.md"), Self.root.appending(path: "CLAUDE.md"), Self.root.appending(path: "extension/manifest.json")]
        for file in sources {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["read_roots", "write_roots", "readRoots", "writeRoots", "--read-roots", "Folders Claude may"] {
                #expect(!text.contains(word), "\(file.lastPathComponent): \(word)")
            }
        }
    }

    @Test("Swift, shell and property-list files hold no comment, apart from what a tool reads")
    func noComments() throws {
        let kinds: [(folder: String, extensions: Set<String>, marker: String, allowed: [String])] = [
            ("Sources", ["swift"], "//", []), ("Tests", ["swift"], "//", []),
            ("scripts", ["sh"], "#", ["#!"]), ("Resources", ["plist"], "<!--", []),
        ]
        var found: [String] = []
        for kind in kinds {
            for file in files(under: kind.folder, extensions: kind.extensions) {
                let text = try String(contentsOf: file, encoding: .utf8)
                for (number, line) in text.components(separatedBy: "\n").enumerated() {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix(kind.marker) && !kind.allowed.contains(where: trimmed.hasPrefix) {
                        found.append("\(file.lastPathComponent):\(number + 1)")
                    }
                }
            }
        }
        let package = try String(contentsOf: Self.root.appending(path: "Package.swift"), encoding: .utf8)
        found += package.components(separatedBy: "\n").enumerated()
            .filter { $0.element.hasPrefix("//") && !$0.element.hasPrefix("// swift-tools-version") }
            .map { "Package.swift:\($0.offset + 1)" }
        #expect(found.isEmpty, "\(found)")
    }
}
