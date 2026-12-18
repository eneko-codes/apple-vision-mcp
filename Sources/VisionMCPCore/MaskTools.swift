import CoreGraphics
import CoreML
import CoreVideo
import Foundation
import ImageIO
import Vision

extension SystemVisionStore {

    func outputPath(_ call: VisionCall) -> String? { call.writePaths["outputURL"] }

    static func imageValue(_ image: CGImage, pixelFormat: OSType?, output: String?) throws -> Value {
        if let output { try ImageFiles.write(image, to: output) }
        var fields: [String: Value] = [
            "width": .int(image.width), "height": .int(image.height),
            "outputURL": output.map { .string($0) } ?? .null,
        ]
        if let pixelFormat { fields["pixelFormat"] = .int(Int(pixelFormat)) }
        return .object(fields)
    }

    func saliency(_ call: VisionCall) async throws -> VisionOutcome {
        let output = outputPath(call)
        let result: SaliencyImageObservation
        if call.string("request") == "objectness" {
            result = try await call.run(
                GenerateObjectnessBasedSaliencyImageRequest(
                    try call.revision(GenerateObjectnessBasedSaliencyImageRequest.supportedRevisions)))
        } else {
            result = try await call.run(
                GenerateAttentionBasedSaliencyImageRequest(
                    try call.revision(GenerateAttentionBasedSaliencyImageRequest.supportedRevisions)))
        }
        let heatMap = try Self.imageValue(try result.heatMap.cgImage, pixelFormat: result.heatMap.pixelFormat, output: output)
        return VisionOutcome(
            header: ["heatMap": heatMap], rowsName: "salientObjects",
            rows: result.salientObjects.map(Encode.rectangle))
    }

    func detectRectangles(_ call: VisionCall) async throws -> VisionOutcome {
        if call.string("request") == "documentSegmentation" {
            let output = outputPath(call)
            let result = try await call.run(
                DetectDocumentSegmentationRequest(try call.revision(DetectDocumentSegmentationRequest.supportedRevisions)))
            guard let document = result else {
                return VisionOutcome(
                    header: ["globalSegmentationMask": .null], rowsName: "rectangles", rows: [],
                    notices: output == nil ? [] : ["Nothing was written to outputURL."])
            }
            let mask = try Self.imageValue(
                try document.globalSegmentationMask.cgImage, pixelFormat: document.globalSegmentationMask.pixelFormat,
                output: output)
            let row: Value = [
                "boundingBox": Encode.rect(document.boundingBox), "corners": Encode.corners(document),
                "confidence": Encode.number(document.confidence),
            ]
            return VisionOutcome(header: ["globalSegmentationMask": mask], rowsName: "rectangles", rows: [row])
        }
        guard call.writePaths["outputURL"] == nil else {
            throw ToolError.badArgument(
                name: "outputURL", reason: "only the documentSegmentation request has a mask to write")
        }
        var request = DetectRectanglesRequest(try call.revision(DetectRectanglesRequest.supportedRevisions))
        if let value = call.float("minimumAspectRatio") { request.minimumAspectRatio = value }
        if let value = call.float("maximumAspectRatio") { request.maximumAspectRatio = value }
        if let value = call.float("quadratureToleranceDegrees") { request.quadratureToleranceDegrees = value }
        if let value = call.float("minimumSize") { request.minimumSize = value }
        if let value = call.float("minimumConfidence") { request.minimumConfidence = value }
        if let value = call.int("maximumObservations") { request.maximumObservations = value }
        return VisionOutcome(rowsName: "rectangles", rows: try await call.run(request).map(Encode.rectangle))
    }

    private static func qualityLevel(_ name: String?) -> GeneratePersonSegmentationRequest.QualityLevel? {
        switch name {
        case "accurate": .accurate
        case "balanced": .balanced
        case "fast": .fast
        default: nil
        }
    }

    func generateMask(_ call: VisionCall) async throws -> VisionOutcome {
        let output = outputPath(call)
        let kind = call.string("request") ?? "foregroundInstanceMask"
        if kind == "personSegmentation" {
            let request = GeneratePersonSegmentationRequest(
                try call.revision(GeneratePersonSegmentationRequest.supportedRevisions))
            if let level = Self.qualityLevel(call.string("qualityLevel")) { request.qualityLevel = level }
            let result = try await call.run(request)
            let image = try Self.imageValue(try result.cgImage, pixelFormat: result.pixelFormat, output: output)
            var header = image.objectValue ?? [:]
            header["allInstances"] = .array([])
            header["instances"] = .array([])
            return VisionOutcome(header: header)
        }

        let handler = try call.handler()
        let observation: InstanceMaskObservation?
        if kind == "personInstanceMask" {
            observation = try await handler.perform(
                call.request(GeneratePersonInstanceMaskRequest(try call.revision(GeneratePersonInstanceMaskRequest.supportedRevisions))))
        } else {
            observation = try await handler.perform(
                call.request(
                    GenerateForegroundInstanceMaskRequest(try call.revision(GenerateForegroundInstanceMaskRequest.supportedRevisions))))
        }
        guard let observation else {
            return VisionOutcome(
                header: ["allInstances": .array([]), "instances": .array([]), "outputURL": .null],
                notices: [
                    Self.emptyReading
                        + (output == nil ? "" : " Nothing was written to outputURL.")
                ])
        }
        let all = observation.allInstances
        var instances = all
        if let asked = call.arguments["instances"]?.arrayValue?.compactMap(\.intValue) {
            instances = IndexSet(asked)
            let missing = asked.filter { !all.contains($0) }
            if let first = missing.first {
                throw ToolError.badArgument(
                    name: "instances",
                    reason: "\(first) is not an instance Vision found; allInstances is \(all.map(String.init).joined(separator: ", "))")
            }
        }
        var header: [String: Value] = [
            "allInstances": .array(all.map { .int($0) }), "instances": .array(instances.map { .int($0) }),
            "outputURL": .null,
        ]
        if let output {
            let buffer: CVPixelBuffer
            switch call.string("output") ?? "scaledMask" {
            case "mask": buffer = try observation.generateMask(for: instances)
            case "maskedImage":
                buffer = try observation.generateMaskedImage(
                    for: instances, imageFrom: handler,
                    croppedToInstancesExtent: call.bool("croppedToInstancesExtent") ?? false)
            default: buffer = try observation.generateScaledMask(for: instances, scaledToImageFrom: handler)
            }
            let image = try ImageFiles.image(from: buffer)
            header["outputURL"] = .string(output)
            header["width"] = .int(image.width)
            header["height"] = .int(image.height)
            try ImageFiles.write(image, to: output)
        }
        return VisionOutcome(header: header)
    }

    func segmentObject(_ call: VisionCall) async throws -> VisionOutcome {
        let output = outputPath(call)
        let point = VisionCall.point(call.arguments["seedPoint"])
        let box = VisionCall.rect(call.arguments["seedBox"])
        let scribble = call.readPaths["seedScribbleBuffer"]?.first
        guard [point != nil, box != nil, scribble != nil].filter({ $0 }).count == 1 else {
            throw ToolError.badArgument(
                name: "seedPoint", reason: "give exactly one of seedPoint, seedBox and seedScribbleBuffer")
        }
        let included = (call.arguments["includedPoints"]?.arrayValue ?? []).compactMap { VisionCall.point($0) }
        let excluded = (call.arguments["excludedPoints"]?.arrayValue ?? []).compactMap { VisionCall.point($0) }
        let allowed = box != nil ? ToolCatalog.segmentationPointsWithBox : ToolCatalog.segmentationPointsWithPoint
        guard included.count + excluded.count <= allowed else {
            throw ToolError.badArgument(
                name: "includedPoints",
                reason: "\(included.count + excluded.count) points exceed the \(allowed) this seed allows")
        }

        let revision = try call.revision(GenerateIterativeSegmentationRequest.supportedRevisions)
        let request: GenerateIterativeSegmentationRequest
        if let point {
            request = GenerateIterativeSegmentationRequest(seedPoint: point, revision)
        } else if let box {
            request = GenerateIterativeSegmentationRequest(seedBox: box, revision)
        } else if let scribble {
            request = GenerateIterativeSegmentationRequest(
                seedScribbleBuffer: CVReadOnlyPixelBuffer(unsafeBuffer: try Self.grayBuffer(from: URL(fileURLWithPath: scribble))),
                revision)
        } else {
            throw ToolError.missingArgument("seedPoint")
        }
        for item in included { try request.addIncludedPoint(item) }
        for item in excluded { try request.addExcludedPoint(item) }
        switch call.string("qualityLevel") {
        case "accurate": request.qualityLevel = .accurate
        case "fast": request.qualityLevel = .fast
        case "balanced": request.qualityLevel = .balanced
        default: break
        }

        let status = await request.assetStatus
        if case .ready = status {
        } else {
            guard call.bool("downloadAssets") == true else {
                throw ToolError.assetsNotReady(status: await assetStatus())
            }
            try await request.downloadAssets()
        }
        guard let result = try await call.run(request) else {
            return VisionOutcome(
                header: ["mask": .null], notices: [Self.emptyReading + (output == nil ? "" : " Nothing was written to outputURL.")])
        }
        return VisionOutcome(
            header: ["mask": try Self.imageValue(try result.cgImage, pixelFormat: result.pixelFormat, output: output)])
    }

    static func grayBuffer(from url: URL) throws -> CVPixelBuffer {
        try FileAccess.requireReadable(url.path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw ToolError.notAnImage(path: url.path) }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_OneComponent8, nil, &buffer)
        guard let buffer else { throw ToolError.visionFailure("the scribble buffer could not be created") }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { throw ToolError.visionFailure("the scribble buffer could not be drawn") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buffer
    }

    func registerImages(_ call: VisionCall) async throws -> VisionOutcome {
        let source = try ImageFiles.validated(try call.readURL("sourceURL"))
        let target = try ImageFiles.validated(try call.readURL("targetURL"))
        let handler = TargetedImageRequestHandler(sourceURL: source, targetURL: target, orientation: call.orientation)
        switch call.string("request") ?? "translational" {
        case "homographic":
            let result = try await handler.perform(
                TrackHomographicImageRegistrationRequest(
                    try call.revision(TrackHomographicImageRegistrationRequest.supportedRevisions)))
            let matrix = result.warpTransform
            let rows = (0..<3).map { row in
                Value.array((0..<3).map { Encode.number(matrix[$0][row]) })
            }
            return VisionOutcome(
                header: ["warpTransform": .array(rows), "confidence": Encode.number(result.confidence)])
        case "opticalFlow":
            let request = TrackOpticalFlowRequest(try call.revision(TrackOpticalFlowRequest.supportedRevisions))
            switch call.string("computationAccuracy") {
            case "low": request.computationAccuracy = .low
            case "medium": request.computationAccuracy = .medium
            case "high": request.computationAccuracy = .high
            case "veryHigh": request.computationAccuracy = .veryHigh
            default: break
            }
            guard let flow = try await handler.perform(request) else {
                return VisionOutcome(header: ["size": .null], rowsName: "flow", rows: [])
            }
            let points =
                (call.arguments["points"]?.arrayValue ?? []).compactMap { VisionCall.point($0) }
            let asked = points.isEmpty ? [NormalizedPoint(x: 0.5, y: 0.5)] : points
            let rows = asked.map { point -> Value in
                let (dx, dy) = flow.flow(at: point)
                return ["x": Encode.number(point.x), "y": Encode.number(point.y), "dx": Encode.number(dx), "dy": Encode.number(dy)]
            }
            return VisionOutcome(
                header: [
                    "size": ["width": Encode.number(flow.size.width), "height": Encode.number(flow.size.height)],
                    "pixelFormat": .int(Int(flow.pixelFormat)),
                ], rowsName: "flow", rows: rows)
        default:
            let result = try await handler.perform(
                TrackTranslationalImageRegistrationRequest(
                    try call.revision(TrackTranslationalImageRegistrationRequest.supportedRevisions)))
            return VisionOutcome(
                header: [
                    "alignmentTransform": Encode.transform(result.alignmentTransform),
                    "confidence": Encode.number(result.confidence),
                ])
        }
    }

    func performCoreML(_ call: VisionCall) async throws -> VisionOutcome {
        let output = outputPath(call)
        let model = try call.readURL("model")
        guard model.pathExtension == "mlmodelc" else {
            throw ToolError.badArgument(name: "model", reason: "a compiled model folder ending in .mlmodelc was expected")
        }
        try FileAccess.requireReadable(model.path, kind: .folder)
        let container = try CoreMLModelContainer(model: try MLModel(contentsOf: model))
        var request = CoreMLRequest(model: container, try call.revision(CoreMLRequest.supportedRevisions))
        if let action = call.cropAndScale() { request.cropAndScaleAction = action }
        let observations = try await call.run(request)
        var rows: [Value] = []
        var clipped = 0
        for observation in observations {
            switch observation {
            case let item as ClassificationObservation:
                rows.append(Encode.classification(item))
            case let item as CoreMLFeatureValueObservation:
                let description = "\(item.featureValue)"
                if description.count > ToolCatalog.featureDescriptionWidth { clipped += 1 }
                rows.append(
                    [
                        "featureName": .string(item.featureName),
                        "description": .string(String(description.prefix(ToolCatalog.featureDescriptionWidth))),
                    ])
            case let item as PixelBufferObservation:
                rows.append(try Self.imageValue(try item.cgImage, pixelFormat: item.pixelFormat, output: rows.contains { $0.objectValue?["outputURL"]?.stringValue != nil } ? nil : output))
            case let item as RecognizedObjectObservation:
                rows.append(Encode.animal(item))
            default:
                rows.append(["description": .string("\(observation)")])
            }
        }
        let notices =
            clipped > 0
            ? ["description is clipped to \(ToolCatalog.featureDescriptionWidth) characters in \(clipped) rows; Core ML's own feature value cannot be read in full here."]
            : []
        return VisionOutcome(rowsName: "observations", rows: rows, notices: notices)
    }
}
