import AVFoundation
import CoreMedia
import Foundation
import Vision

extension SystemVisionStore {

    private static func row(_ observation: some VisionObservation, _ value: Value) -> Value {
        ["timeRange": Encode.timeRange(observation.timeRange), "observation": value]
    }

    private struct Collected {
        var rows: [Value] = []
        var complete = true
        var partialAfter: Int?
    }

    private static func collect<Request: VisionRequest>(
        _ processor: VideoProcessor, _ request: Request, cadence: VideoProcessor.Cadence?,
        timeRange: CMTimeRange?, budget: Int, deadline: ContinuousClock.Instant,
        encode: (Request.Result) throws -> [Value]
    ) async throws -> Collected {
        let stream = try await processor.addRequest(request, cadence: cadence)
        processor.startAnalysis(of: timeRange)
        var collected = Collected()
        for try await result in stream {
            collected.rows += try encode(result)
            if collected.rows.count >= budget {
                collected.complete = false
                break
            }
            if ContinuousClock.now >= deadline {
                collected.complete = false
                collected.partialAfter = collected.rows.count
                break
            }
        }
        await processor.cancel()
        return collected
    }

    func processVideo(_ call: VisionCall) async throws -> VisionOutcome {
        let url = try call.readURL()
        try FileAccess.requireReadable(url.path)
        let request = call.string("request") ?? ""
        if request.lowercased().contains("face") {
            try VisionTools.refuseFaceRequests(["request": .string(request)])
        }
        let processor = VideoProcessor(url)

        var cadence: VideoProcessor.Cadence?
        if let fields = call.object("cadence") {
            switch (fields["timeInterval"]?.doubleValue, fields["frameInterval"]?.intValue) {
            case (let seconds?, nil): cadence = .timeInterval(CMTime(seconds: seconds, preferredTimescale: 600))
            case (nil, let frames?): cadence = .frameInterval(frames)
            case (nil, nil): break
            default:
                throw ToolError.badArgument(name: "cadence", reason: "give timeInterval or frameInterval, not both")
            }
        }
        var timeRange: CMTimeRange?
        if let fields = call.object("timeRange"), let start = fields["start"]?.doubleValue,
            let duration = fields["duration"]?.doubleValue
        {
            timeRange = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                duration: CMTime(seconds: duration, preferredTimescale: 600))
        }
        let budget = call.rowBudget
        let deadline = call.deadline

        func run<Request: VisionRequest>(_ request: Request, encode: (Request.Result) throws -> [Value]) async throws
            -> VisionOutcome
        {
            let collected = try await Self.collect(
                processor, request, cadence: cadence, timeRange: timeRange, budget: budget,
                deadline: deadline, encode: encode)
            let notices =
                request is DetectContoursRequest
                ? ["normalizedPoints is clipped to \(ToolCatalog.defaultPointsPerContour) points in each contour; pointCount is the full count."]
                : []
            return VisionOutcome(
                rowsName: "results", rows: collected.rows, complete: collected.complete,
                partialAfter: collected.partialAfter, notices: notices)
        }
        func each<Observation: VisionObservation>(_ items: [Observation], _ make: (Observation) -> Value) -> [Value] {
            items.map { Self.row($0, make($0)) }
        }

        switch request {
        case "recognizeText":
            return try await run(RecognizeTextRequest()) { each($0) { Encode.text($0, candidates: 1) } }
        case "detectBarcodes":
            return try await run(DetectBarcodesRequest()) { each($0, Encode.barcode) }
        case "detectTextRectangles":
            return try await run(DetectTextRectanglesRequest()) { each($0, Encode.textRectangle) }
        case "classifyImage":
            return try await run(ClassifyImageRequest()) { each($0, Encode.classification) }
        case "detectRectangles":
            return try await run(DetectRectanglesRequest()) { each($0, Encode.rectangle) }
        case "detectHorizon":
            return try await run(DetectHorizonRequest()) { result in
                result.map { [Self.row($0, Encode.horizon($0))] } ?? []
            }
        case "detectContours":
            return try await run(DetectContoursRequest()) { result in
                let rows = try result.topLevelContours.flatMap {
                    try Encode.contours($0, maxPoints: ToolCatalog.defaultPointsPerContour, epsilon: nil)
                }
                return rows.map { Self.row(result, $0) }
            }
        case "detectHumanRectangles":
            return try await run(DetectHumanRectanglesRequest()) { each($0, Encode.human) }
        case "detectHumanBodyPose":
            return try await run(DetectHumanBodyPoseRequest()) { each($0) { Encode.bodyPose($0, hands: true) } }
        case "detectHumanHandPose":
            return try await run(DetectHumanHandPoseRequest()) { each($0, Encode.handPose) }
        case "recognizeAnimals":
            return try await run(RecognizeAnimalsRequest()) { each($0, Encode.animal) }
        case "calculateImageAestheticsScores":
            return try await run(CalculateImageAestheticsScoresRequest()) { result in
                [Self.row(result, ["overallScore": Encode.number(result.overallScore), "isUtility": .bool(result.isUtility)])]
            }
        case "generateAttentionBasedSaliencyImage":
            return try await run(GenerateAttentionBasedSaliencyImageRequest()) { result in
                each(result.salientObjects, Encode.rectangle).map { $0 }
            }
        case "generateObjectnessBasedSaliencyImage":
            return try await run(GenerateObjectnessBasedSaliencyImageRequest()) { result in
                each(result.salientObjects, Encode.rectangle).map { $0 }
            }
        case "trackObject":
            guard let box = VisionCall.rect(call.arguments["boundingBox"]) else {
                throw ToolError.missingArgument("boundingBox")
            }
            let tracker = TrackObjectRequest(detectedObject: DetectedObjectObservation(boundingBox: box))
            return try await run(tracker) { result in
                result.map { [Self.row($0, Encode.detectedObject($0))] } ?? []
            }
        case "trackRectangle":
            guard let corners = call.object("corners"), let topLeft = VisionCall.point(corners["topLeft"]),
                let topRight = VisionCall.point(corners["topRight"]),
                let bottomRight = VisionCall.point(corners["bottomRight"]),
                let bottomLeft = VisionCall.point(corners["bottomLeft"])
            else { throw ToolError.missingArgument("corners") }
            let tracker = TrackRectangleRequest(
                detectedRectangle: RectangleObservation(
                    topLeft: topLeft, topRight: topRight, bottomRight: bottomRight, bottomLeft: bottomLeft))
            switch call.string("trackingLevel") {
            case "fast": tracker.trackingLevel = .fast
            case "accurate": tracker.trackingLevel = .accurate
            default: break
            }
            return try await run(tracker) { result in
                result.map { [Self.row($0, Encode.rectangle($0))] } ?? []
            }
        case "detectTrajectories":
            let detector = DetectTrajectoriesRequest(
                trajectoryLength: call.int("trajectoryLength") ?? ToolCatalog.minimumTrajectoryLength)
            if let value = call.float("objectMinimumNormalizedRadius") { detector.objectMinimumNormalizedRadius = value }
            if let value = call.float("objectMaximumNormalizedRadius") { detector.objectMaximumNormalizedRadius = value }
            return try await run(detector) { each($0, Encode.trajectory) }
        default:
            throw ToolError.badArgument(name: "request", reason: "'\(ToolStandard.echo(request))' is not a video request")
        }
    }
}
