import Foundation

public enum VisionMCPServer {
    public static let name = "apple-vision-mcp"
    public static let version = "1.0.0"

    public static let instructions = """
        Runs Apple's Vision framework on images and video on this Mac. It reads files in \
        ~/Desktop, ~/Documents, ~/Code and ~/Downloads and creates new PNG files only in \
        ~/Downloads, never over an existing file; macOS enforces those folders. A PDF is refused. \
        Coordinates are normalized to the image with the origin at the lower left. Faces come only \
        from vision_detect_faces. Row results are paged with limit and offset. Only \
        vision_segment_object uses the network, and only with downloadAssets=true. A call not \
        finished after \(ToolCatalog.timeout.components.seconds) seconds is abandoned. Each tool's \
        description and arguments say the rest.
        """

    public static func run(store: any VisionStore = SystemVisionStore()) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: VisionTools(store: store), log: CallLog(server: name).append))
    }

    public static func handler(tools: VisionTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version, instructions: instructions,
            catalog: ToolCatalog.all(), tools: tools, log: log)
    }
}
