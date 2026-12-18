import CoreGraphics
import Foundation
import Testing
import Vision

@testable import VisionMCPCore

@Suite("Video and observations", .serialized, .needsVisionHardware)
struct VideoTests {

    private let harness = RealHarness()

    private func codeFrames(count: Int) -> [CGImage] {
        (0..<count).map { _ in
            let context = Drawing.canvas(640, 480)
            context.draw(Drawing.qrCode("REF-000123", scale: 8), in: CGRect(x: 200, y: 120, width: 240, height: 240))
            return context.makeImage()!
        }
    }

    private func squareFrames(count: Int) -> [CGImage] {
        (0..<count).map { index in
            let context = Drawing.canvas(640, 480)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 100 + 20 * index, y: 200, width: 100, height: 100))
            return context.makeImage()!
        }
    }

    private func results(_ fields: [String: Value]) throws -> [[String: Value]] {
        try #require(fields["results"]?.arrayValue).compactMap(\.objectValue)
    }

    @Test("Barcodes are read from the frames of a generated video, with each frame's time range")
    func barcodes() async throws {
        let video = try await harness.video(frames: codeFrames(count: 8), framesPerSecond: 4, as: "codes.mov")
        let output = try await harness.succeed(
            ToolCatalog.videoName, ["url": .string(video), "request": "detectBarcodes", "limit": 100])
        let found = try results(output.fields)
        #expect(found.count >= 4)
        let observation = try #require(found.first?["observation"]?.objectValue)
        #expect(observation["payloadString"] == "REF-000123")
        #expect(found.first?["timeRange"]?.objectValue?["start"]?.doubleValue != nil)
        let starts = found.compactMap { $0["timeRange"]?.objectValue?["start"]?.doubleValue }
        #expect(starts == starts.sorted())
    }

    @Test("A cadence of one frame in four reads fewer frames, and a time range reads only its part")
    func cadenceAndRange() async throws {
        let video = try await harness.video(frames: codeFrames(count: 16), framesPerSecond: 4, as: "long.mov")
        func count(_ extra: [String: Value]) async throws -> Int {
            let output = try await harness.succeed(
                ToolCatalog.videoName,
                ["url": .string(video), "request": "detectBarcodes", "limit": 100].merging(extra) { $1 })
            return try results(output.fields).count
        }
        let every = try await count([:])
        let sparse = try await count(["cadence": ["frameInterval": 4]])
        let early = try await count(["timeRange": ["start": 0.0, "duration": 1.0]])
        #expect(sparse < every)
        #expect(early < every)
        #expect(sparse >= 1 && early >= 1)
    }

    @Test("A moving square is tracked from its first box")
    func tracking() async throws {
        let video = try await harness.video(frames: squareFrames(count: 10), framesPerSecond: 10, as: "square.mov")
        let start: [String: Value] = [
            "x": .double(100.0 / 640), "y": .double(200.0 / 480), "width": .double(100.0 / 640),
            "height": .double(100.0 / 480),
        ]
        let arguments: [String: Value] = [
            "url": .string(video), "request": "trackObject", "boundingBox": .object(start),
        ]
        let output = try await harness.succeed(ToolCatalog.videoName, arguments)
        let observations = try results(output.fields).compactMap { $0["observation"]?.objectValue }
        let boxes = observations.compactMap { $0["boundingBox"]?.objectValue }
        #expect(boxes.count >= 5)
        let positions = boxes.compactMap { $0["x"]?.doubleValue }
        #expect((positions.last ?? 0) > (positions.first ?? 1))
        let missing = await harness.run(ToolCatalog.videoName, ["url": .string(video), "request": "trackObject"])
        #expect(missing.isError && missing.text.contains("boundingBox"))
        let corners = await harness.run(ToolCatalog.videoName, ["url": .string(video), "request": "trackRectangle"])
        #expect(corners.isError && corners.text.contains("corners"))
    }

    @Test("Every image request of the video tool runs on a generated video")
    func everyRequest() async throws {
        let video = try await harness.video(frames: squareFrames(count: 6), framesPerSecond: 6, as: "square.mov")
        for request in ToolCatalog.videoRequests where !["trackObject", "trackRectangle"].contains(request) {
            let output = await harness.run(
                ToolCatalog.videoName, ["url": .string(video), "request": .string(request), "limit": 5])
            #expect(!output.isError, "\(request): \(output.text)")
        }
    }

    @Test("Face requests, an unknown request and two cadences at once are refused, and nothing in the video request list names a face")
    func refusals() async throws {
        let video = try await harness.video(frames: squareFrames(count: 2), framesPerSecond: 2, as: "short.mov")
        for request in ["detectFaceRectangles", "detectFaceLandmarks", "faceCaptureQuality", "DETECTFACE"] {
            let output = await harness.run(ToolCatalog.videoName, ["url": .string(video), "request": .string(request)])
            #expect(output.isError && output.text.contains("vision_detect_faces"), "\(request)")
        }
        #expect(!ToolCatalog.videoRequests.contains { $0.lowercased().contains("face") })
        let unknown = await harness.run(ToolCatalog.videoName, ["url": .string(video), "request": "detectTelepathy"])
        #expect(unknown.isError)
        let cadence: [String: Value] = ["timeInterval": .double(1.0), "frameInterval": .int(2)]
        let both = await harness.run(
            ToolCatalog.videoName,
            ["url": .string(video), "request": "detectBarcodes", "cadence": .object(cadence)])
        #expect(both.isError && both.text.contains("not both"))
        let notVideo = await harness.run(
            ToolCatalog.videoName, ["url": .string(harness.path("absent.mov")), "request": "detectBarcodes"])
        #expect(notVideo.isError)
        let range: [String: Value] = ["start": .double(0), "duration": .double(0)]
        let duration = await harness.run(
            ToolCatalog.videoName,
            ["url": .string(video), "request": "detectBarcodes", "timeRange": .object(range)])
        #expect(duration.text.contains("duration=0.0 is outside 0.001"))
    }

    @Test("A call that runs out of its analysis budget returns what it read and says it is partial")
    func partial() async throws {
        let video = try await harness.video(frames: codeFrames(count: 8), framesPerSecond: 4, as: "codes.mov")
        let tools = VisionTools(store: SystemVisionStore(), analysisBudget: .zero)
        let output = await tools.handle(
            ToolCall(name: ToolCatalog.videoName, arguments: ["url": .string(video), "request": "detectBarcodes"]))
        #expect(!output.isError, "\(output.text)")
        #expect(output.text.contains("Partial: the time limit was reached"))
    }
}

@Suite("Observations built in code")
struct ObservationConversionTests {

    @Test("A face observation keeps its box and turns roll, yaw and pitch into degrees")
    func face() throws {
        let legacy = VNFaceObservation(
            requestRevision: 3, boundingBox: CGRect(x: 0.2, y: 0.3, width: 0.4, height: 0.5),
            roll: NSNumber(value: Double.pi / 2), yaw: NSNumber(value: -Double.pi / 4), pitch: NSNumber(value: 0))
        let encoded = try #require(Encode.face(FaceObservation(legacy)).objectValue)
        let box = try #require(encoded["boundingBox"]?.objectValue)
        #expect(abs(try #require(box["x"]?.doubleValue) - 0.2) < 1e-6)
        #expect(abs(try #require(box["height"]?.doubleValue) - 0.5) < 1e-6)
        #expect(abs(try #require(encoded["roll"]?.doubleValue) - 90) < 1e-3)
        #expect(abs(try #require(encoded["yaw"]?.doubleValue) + 45) < 1e-3)
        #expect(encoded["pitch"]?.doubleValue == 0)
        #expect(encoded["landmarks"] == nil && encoded["captureQuality"] == nil)
    }

    @Test("A person observation keeps its box and whether it is an upper body")
    func human() throws {
        let legacy = VNHumanObservation(boundingBox: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.8))
        let encoded = try #require(Encode.human(HumanObservation(legacy)).objectValue)
        #expect(abs(try #require(encoded["boundingBox"]?.objectValue?["height"]?.doubleValue) - 0.8) < 1e-6)
        #expect(encoded["isUpperBodyOnly"]?.boolValue != nil)
        #expect(encoded["confidence"]?.doubleValue != nil)
    }

    @Test("An animal observation without labels keeps its box and an empty label list")
    func animal() throws {
        let legacy = VNRecognizedObjectObservation(boundingBox: CGRect(x: 0.5, y: 0.5, width: 0.25, height: 0.25))
        let encoded = try #require(Encode.animal(RecognizedObjectObservation(legacy)).objectValue)
        #expect(encoded["labels"] == .array([]))
        #expect(abs(try #require(encoded["boundingBox"]?.objectValue?["x"]?.doubleValue) - 0.5) < 1e-6)
    }
}
