import Foundation

public enum ToolError: Error, Equatable {
    case noReadRootsConfigured
    case noUsableReadRoots(configured: Int)
    case pathOutOfScope(requested: String, resolved: String, readRoots: [String])
    case missingArgument(String)
    case badArgument(name: String, reason: String)
    case notFound(path: String)
    case unreadableImage(path: String)
    case lockedPDF(path: String)
    case permissionDenied(path: String, detail: String)
    case storeFailure(String)
    case unknownTool(String)
    case timedOut(seconds: Int)

    /// How many of the configured folders an error names; the rest are only counted.
    static let namedRoots = 5

    public var message: String {
        switch self {
        case .noReadRootsConfigured:
            return """
                This server has no read roots configured, so it can see nothing at all.

                That is the safe default, not a fault: an unconfigured server would
                otherwise start with the whole disk in reach. Name the folders Claude
                may look inside in:
                  Claude Desktop → Settings → Extensions → Vision → Folders Claude may read

                Nothing outside that list can be opened.
                """

        case .noUsableReadRoots(let configured):
            return """
                None of the \(configured) folders configured for this server is an absolute \
                path, so none of them governs anything and no file can be opened. \
                vision_status lists them. Change them in Claude Desktop → Settings → \
                Extensions → Vision → Folders Claude may read.
                """

        case .pathOutOfScope(let requested, let resolved, let readRoots):
            let named = readRoots.prefix(Self.namedRoots).map { ToolStandard.echo($0) }
            let others = readRoots.count - named.count
            let scope =
                readRoots.isEmpty
                ? "(none configured)"
                : named.joined(separator: ", ") + (others > 0 ? " and \(others) more" : "")
            let resolution =
                resolved == requested
                ? ""
                : "\n\nIt resolves to:\n  \(ToolStandard.echo(resolved))\n(symlinks and .. are followed before the check, always)."
            return """
                Path '\(ToolStandard.echo(requested))' is outside the scope this extension was configured with.\
                \(resolution)

                Readable folders: \(scope)

                This is not something to work around: the person installing the extension
                chose those folders in its settings, deliberately keeping everything else
                out of reach. Change them in Claude Desktop → Settings → Extensions.
                """

        case .missingArgument(let name):
            return "Missing required argument '\(name)'."

        case .badArgument(let name, let reason):
            return "Argument '\(name)' is not valid: \(reason)"

        case .notFound(let path):
            return "Nothing exists at '\(ToolStandard.echo(path))'."

        case .unreadableImage(let path):
            return """
                '\(ToolStandard.echo(path))' could not be decoded as an image.

                This server accepts what ImageIO reads — PNG, JPEG, HEIC, TIFF, GIF, BMP —
                and PDF files, which it renders page by page.
                """

        case .lockedPDF(let path):
            return """
                '\(ToolStandard.echo(path))' is a PDF locked with a password. This server \
                takes no password, so it cannot render its pages.
                """

        case .permissionDenied(let path, let detail):
            return """
                macOS refused access to '\(ToolStandard.echo(path))': \(ToolStandard.echo(detail))

                The path is inside the configured scope, so this is a system permission,
                not this server's allow-list. Two different grants can be missing:

                For Desktop, Documents, Downloads, a removable volume or a network volume:
                  System Settings → Privacy & Security → Files and Folders → enable that
                  switch under "apple-vision-mcp"

                For anywhere else — iCloud Drive, another folder in the home, another user's folder:
                  System Settings → Privacy & Security → Full Disk Access → add and enable
                  "apple-vision-mcp"

                Then restart Claude Desktop: the permission is resolved when the process
                starts. Full Disk Access has no consent dialog — it is never requested,
                only granted by hand.
                """

        case .storeFailure(let detail):
            return "Reading the file failed: \(ToolStandard.echo(detail))"

        case .unknownTool(let name):
            return "'\(ToolStandard.echo(name))' is not a tool of this server."

        case .timedOut(let seconds):
            return """
                The call did not finish within \(seconds) seconds and was abandoned. This \
                server only reads, so nothing was changed.

                Reading a page cannot be interrupted once it has started, so the work may \
                keep running for a moment in the background; its result is discarded. Ask \
                for fewer pages with first_page and last_page, or for a smaller file.
                """
        }
    }
}
