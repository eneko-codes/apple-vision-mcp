import Foundation
import Synchronization

@testable import VisionMCPCore

final class FakeVisionStore: VisionStore {
    private let recorded = Mutex<[VisionCall]>([])
    let outcome: VisionOutcome

    init(outcome: VisionOutcome = VisionOutcome()) {
        self.outcome = outcome
    }

    var calls: [VisionCall] { recorded.withLock { $0 } }

    func assetStatus() async -> String { "notReady" }

    func perform(_ call: VisionCall) async throws -> VisionOutcome {
        recorded.withLock { $0.append(call) }
        return outcome
    }
}

actor Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

struct HeldVisionStore: VisionStore {
    let gate: Gate

    func assetStatus() async -> String { "notReady" }

    func perform(_ call: VisionCall) async throws -> VisionOutcome {
        await gate.wait()
        return VisionOutcome()
    }
}

struct FailingVisionStore: VisionStore {
    let error: any Error

    func assetStatus() async -> String { "notReady" }

    func perform(_ call: VisionCall) async throws -> VisionOutcome { throw error }
}
