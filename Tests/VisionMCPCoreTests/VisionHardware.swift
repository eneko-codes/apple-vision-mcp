import Foundation
import Testing

extension Trait where Self == ConditionTrait {
    /// For a test that runs real text recognition or barcode detection on a synthetic file.
    /// Vision never returns on GitHub's macOS virtual machines, so such a test runs on a
    /// Mac and is skipped in the workflow; every test against the fakes still runs there.
    static var needsVisionHardware: Self {
        .disabled(
            if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
            "Vision does not return on GitHub's macOS virtual machines")
    }
}
