import Foundation

public enum ToolError: Error, Equatable {
    case outputExists(path: String)
    case outputIsSource(path: String)
    case missingArgument(String)
    case badArgument(name: String, reason: String)
    case notFound(path: String)
    case aliasNotFollowed(FinderAlias.Problem)
    case notAnImage(path: String)
    case isPDF(path: String)
    case notARegularFile(path: String, found: String, wanted: String)
    case macOSRefused(path: String, writing: Bool)
    case filePermissionRefused(path: String, writing: Bool)
    case accessFailed(path: String, detail: String)
    case visionFailure(String)
    case visionRequestFailed(String)
    case assetsNotReady(status: String)
    case unknownTool(String)
    case unknownArguments([String], allowed: [String], in: String?)
    case timedOut(seconds: Int, writes: Bool)

    static let listedCandidates = 5

    static func macOSRefusal(path: String, writing: Bool, home: String = UserHome.path) -> String {
        let folders = Folders.reachable(home: home)
        let reach = "The App Sandbox, which macOS enforces, decides what this server can reach: it can \(Folders.summary(folders))."
        guard let folder = Folders.containing(path, in: folders) else {
            let advice = writing ? "Pass an outputURL inside ~/Downloads." : "Copy the file into one of those folders and pass its new path."
            return "macOS refused access to '\(ToolStandard.echo(path))': it is outside the folders this server can reach. \(reach) \(advice)"
        }
        if writing && !folder.canCreateFiles {
            return """
                macOS refused access to '\(ToolStandard.echo(path))': it is inside \(Folders.shortName(folder)), which this server \
                can only read. \(reach) Pass an outputURL inside ~/Downloads.
                """
        }
        guard folder.isProtectedByPrivacy else {
            return """
                macOS refused access to '\(ToolStandard.echo(path))' although it is inside \(Folders.shortName(folder)), which the \
                sandbox allows. The file or its folder may carry a system flag such as Locked in Finder's Get Info, or an access \
                control entry that denies this server.
                """
        }
        return """
            macOS refused access to '\(ToolStandard.echo(path))' although it is inside \(Folders.shortName(folder)), which the \
            sandbox allows. That is macOS's privacy permission, not the file's own permissions: open System Settings → Privacy & \
            Security → Files & Folders → apple-vision-mcp and turn on \(folder.name). It takes effect at once.
            """
    }

    static func filePermissionRefusal(path: String, writing: Bool) -> String {
        let doing = writing ? "create a file in its folder" : "read it"
        return """
            The file's own permissions do not let this account \(doing): '\(ToolStandard.echo(path))'. macOS reported an ordinary \
            permission error, not a sandbox or privacy refusal, so System Settings is not the fix. Change the permissions of \
            the \(writing ? "folder" : "file"), for example in Finder's Get Info → Sharing & Permissions.
            """
    }

    public var message: String {
        switch self {
        case .outputExists(let path):
            return """
                '\(ToolStandard.echo(path))' already exists. This server never overwrites a file: \
                choose a path that does not exist.
                """

        case .outputIsSource(let path):
            return """
                outputURL '\(ToolStandard.echo(path))' is a file this call reads. This server never overwrites a file, \
                so choose a path that does not exist.
                """

        case .missingArgument(let name):
            return "Missing required argument '\(ToolStandard.echo(name))'."

        case .badArgument(let name, let reason):
            return "Argument '\(ToolStandard.echo(name))' is not valid: \(reason)"

        case .notFound(let path):
            return "Nothing exists at '\(ToolStandard.echo(path))'."

        case .aliasNotFollowed(let problem):
            return problem.localizedDescription

        case .notAnImage(let path):
            return "'\(ToolStandard.echo(path))' could not be decoded as an image by ImageIO."

        case .isPDF(let path):
            return """
                '\(ToolStandard.echo(path))' is a PDF, and Vision reads images. Render its pages \
                to images with pdf_render_pages of apple-pdf-mcp, then pass those images here.
                """

        case .notARegularFile(let path, let found, let wanted):
            return "'\(ToolStandard.echo(path))' is \(found), and \(wanted) was expected."

        case .macOSRefused(let path, let writing):
            return Self.macOSRefusal(path: path, writing: writing)

        case .filePermissionRefused(let path, let writing):
            return Self.filePermissionRefusal(path: path, writing: writing)

        case .accessFailed(let path, let detail):
            return "'\(ToolStandard.echo(path))' could not be opened: \(ToolStandard.echo(detail))."

        case .visionFailure(let detail):
            return "Vision returned an error: \(ToolStandard.echo(detail))"

        case .visionRequestFailed(let detail):
            return """
                Vision returned an error: \(ToolStandard.echo(detail))

                Try the same call again. Vision prepares its models on the first request after \
                this server or the Mac starts, and a first request has failed with an e5rt error \
                that the same request, repeated, did not. If it fails again with an e5rt error, Vision \
                cannot start its model in this process, whatever the image: restart Claude. With any \
                other error, look at the image and the arguments.
                """

        case .assetsNotReady(let status):
            return """
                The segmentation model is not downloaded (status: \(ToolStandard.echo(status))). \
                Vision throws when this request runs before its assets exist. Pass \
                downloadAssets=true to download them, which uses the network; vision_status \
                reports the state.
                """

        case .unknownTool(let name):
            return "'\(ToolStandard.echo(name))' is not a tool of this server."

        case .unknownArguments(let unknown, let allowed, let context):
            let names = unknown.prefix(Self.listedCandidates).map { "'\(ToolStandard.echo($0))'" }
                .joined(separator: ", ")
            let more =
                unknown.count > Self.listedCandidates
                ? " and \(unknown.count - Self.listedCandidates) more" : ""
            let place = context.map { " in \($0)" } ?? ""
            let accepted = allowed.isEmpty ? "none" : allowed.sorted().joined(separator: ", ")
            return "Not an argument\(place): \(names)\(more). It accepts: \(accepted)."

        case .timedOut(let seconds, let writes):
            let consequence =
                writes
                ? "A file may still have been written, or a model download started: look at the output path, and vision_status for the model, before trying again."
                : "This call writes nothing."
            return """
                The call did not finish within \(seconds) seconds and was abandoned. \
                \(consequence) A request already running in Vision cannot be interrupted and \
                finishes in the background; its result is discarded. Ask for less: a smaller \
                image, a regionOfInterest, or for video a shorter timeRange or a larger cadence.
                """
        }
    }
}
