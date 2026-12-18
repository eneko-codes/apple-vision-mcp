import Foundation

public protocol VisionStore: Sendable {
    func assetStatus() async -> String
    func perform(_ call: VisionCall) async throws -> VisionOutcome
}
