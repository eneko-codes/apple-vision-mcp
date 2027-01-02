import Foundation

public enum VisionMCPServer {
    public static let name = "apple-vision-mcp"
    public static let version = "3.1.0"

    public static func run(store: any VisionStore = SystemVisionStore()) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: VisionTools(store: store), log: CallLog(server: name).append))
    }

    public static func handler(tools: VisionTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version,
            catalog: ToolCatalog.all(), tools: FolderChoosing(tools, server: name), log: log)
    }
}
