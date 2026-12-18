import CoreGraphics
import Foundation
import ImageIO
import Vision

public struct SystemVisionStore: VisionStore {

    public init() {}

    public func assetStatus() async -> String {
        switch await GenerateIterativeSegmentationRequest(seedPoint: NormalizedPoint(x: 0.5, y: 0.5)).assetStatus {
        case .notReady: "notReady"
        case .downloading: "downloading"
        case .ready: "ready"
        case .error(let error): "error: \(ToolStandard.echo(String(describing: error)))"
        @unknown default: "unknown"
        }
    }

    public func perform(_ call: VisionCall) async throws -> VisionOutcome {
        switch call.tool {
        case ToolCatalog.listSupportedValuesName: return try listSupportedValues(call)
        case ToolCatalog.recognizeTextName: return try await recognizeText(call)
        case ToolCatalog.recognizeDocumentsName: return try await recognizeDocuments(call)
        case ToolCatalog.detectTextRectanglesName: return try await detectTextRectangles(call)
        case ToolCatalog.detectBarcodesName: return try await detectBarcodes(call)
        case ToolCatalog.classifyImageName: return try await classifyImage(call)
        case ToolCatalog.detectFacesName: return try await detectFaces(call)
        case ToolCatalog.detectHumansName: return try await detectHumans(call)
        case ToolCatalog.detectHumanPoseName: return try await detectHumanPose(call)
        case ToolCatalog.detectAnimalsName: return try await detectAnimals(call)
        case ToolCatalog.featurePrintDistanceName: return try await featurePrintDistance(call)
        case ToolCatalog.aestheticsName: return try await aesthetics(call)
        case ToolCatalog.lensSmudgeName: return try await lensSmudge(call)
        case ToolCatalog.saliencyName: return try await saliency(call)
        case ToolCatalog.contoursName: return try await detectContours(call)
        case ToolCatalog.rectanglesName: return try await detectRectangles(call)
        case ToolCatalog.horizonName: return try await horizon(call)
        case ToolCatalog.maskName: return try await generateMask(call)
        case ToolCatalog.segmentObjectName: return try await segmentObject(call)
        case ToolCatalog.registerImagesName: return try await registerImages(call)
        case ToolCatalog.coreMLName: return try await performCoreML(call)
        case ToolCatalog.videoName: return try await processVideo(call)
        default: throw ToolError.unknownTool(call.tool)
        }
    }

    private func listSupportedValues(_ call: VisionCall) throws -> VisionOutcome {
        let rows = try SupportedValues.rows(
            request: call.string("request") ?? "", recognitionLevel: call.string("recognitionLevel"))
        return VisionOutcome(rowsName: "rows", rows: rows)
    }

    private func recognizeText(_ call: VisionCall) async throws -> VisionOutcome {
        var request = RecognizeTextRequest(try call.revision(RecognizeTextRequest.supportedRevisions))
        if let level = call.string("recognitionLevel") { request.recognitionLevel = level == "fast" ? .fast : .accurate }
        if let languages = call.strings("recognitionLanguages") {
            request.recognitionLanguages = languages.map { Locale.Language(identifier: $0) }
        }
        if let flag = call.bool("automaticallyDetectsLanguage") { request.automaticallyDetectsLanguage = flag }
        if let flag = call.bool("usesLanguageCorrection") { request.usesLanguageCorrection = flag }
        if let words = call.strings("customWords") { request.customWords = words }
        if let fraction = call.float("minimumTextHeightFraction") { request.minimumTextHeightFraction = fraction }
        let candidates = call.int("maxCandidateCount") ?? 1
        let observations = try await call.run(request)
        return VisionOutcome(
            rowsName: "lines", rows: observations.map { Encode.text($0, candidates: candidates) })
    }

    private func recognizeDocuments(_ call: VisionCall) async throws -> VisionOutcome {
        var request = RecognizeDocumentsRequest(try call.revision(RecognizeDocumentsRequest.supportedRevisions))
        if let options = call.object("textRecognitionOptions") {
            var text = request.textRecognitionOptions
            if let value = options["minimumTextHeightFraction"]?.doubleValue { text.minimumTextHeightFraction = Float(value) }
            if let value = options["automaticallyDetectLanguage"]?.boolValue { text.automaticallyDetectLanguage = value }
            if let value = options["recognitionLanguages"]?.arrayValue {
                text.recognitionLanguages = value.compactMap(\.stringValue).map { Locale.Language(identifier: $0) }
            }
            if let value = options["useLanguageCorrection"]?.boolValue { text.useLanguageCorrection = value }
            if let value = options["customWords"]?.arrayValue { text.customWords = value.compactMap(\.stringValue) }
            if let value = options["maximumCandidateCount"]?.intValue { text.maximumCandidateCount = value }
            request.textRecognitionOptions = text
        }
        if let options = call.object("barcodeDetectionOptions") {
            var barcodes = request.barcodeDetectionOptions
            if let value = options["enabled"]?.boolValue { barcodes.enabled = value }
            if let value = options["symbologies"]?.arrayValue {
                barcodes.symbologies = try Self.symbologies(value.compactMap(\.stringValue))
            }
            if let value = options["coalesceCompositeSymbologies"]?.boolValue { barcodes.coalesceCompositeSymbologies = value }
            request.barcodeDetectionOptions = barcodes
        }
        let documents = try await call.run(request)
        var rows: [Value] = []
        for (index, observation) in documents.enumerated() {
            rows += Self.elements(of: observation.document, document: index)
        }
        return VisionOutcome(rowsName: "elements", rows: rows)
    }

    static func elements(of container: DocumentObservation.Container, document: Int) -> [Value] {
        func element(_ kind: String, _ box: NormalizedRect, _ extra: [String: Value]) -> Value {
            var fields = extra
            fields["kind"] = .string(kind)
            fields["document"] = .int(document)
            fields["boundingBox"] = Encode.rect(box)
            return .object(fields)
        }
        func text(_ kind: String, _ text: DocumentObservation.Container.Text) -> Value {
            element(
                kind, text.boundingRegion.boundingBox,
                [
                    "text": .string(text.transcript),
                    "textAlignment": text.textAlignment.map(Encode.name) ?? .null,
                ])
        }
        var rows: [Value] = []
        if let title = container.title { rows.append(text("title", title)) }
        rows += container.paragraphs.map { text("paragraph", $0) }
        for (index, table) in container.tables.enumerated() {
            rows.append(
                element(
                    "table", table.boundingRegion.boundingBox,
                    ["table": .int(index), "rowCount": .int(table.rows.count), "columnCount": .int(table.columns.count)]))
            for cell in table.rows.flatMap({ $0 }) {
                rows.append(
                    element(
                        "tableCell", cell.content.boundingRegion.boundingBox,
                        [
                            "table": .int(index),
                            "rowRange": ["lower": .int(cell.rowRange.lowerBound), "upper": .int(cell.rowRange.upperBound)],
                            "columnRange": ["lower": .int(cell.columnRange.lowerBound), "upper": .int(cell.columnRange.upperBound)],
                            "text": .string(cell.content.text.transcript),
                        ]))
            }
        }
        for list in container.lists {
            let items = list.items.map { item -> Value in
                [
                    "markerType": item.markerType.map(Encode.name) ?? .null,
                    "markerString": .string(item.markerString), "itemString": .string(item.itemString),
                ]
            }
            rows.append(element("list", list.boundingRegion.boundingBox, ["items": .array(items)]))
        }
        for code in container.barcodes {
            var fields = Encode.barcode(code).objectValue ?? [:]
            fields["kind"] = .string("barcode")
            fields["document"] = .int(document)
            rows.append(.object(fields))
        }
        for match in container.text.detectedData {
            rows.append(
                element(
                    "detectedData", match.boundingRegion.boundingBox,
                    ["detail": Encode.codable(match.match.details)]))
        }
        return rows
    }

    static func symbologies(_ names: [String]) throws -> [BarcodeSymbology] {
        try names.map { name in
            guard let found = BarcodeSymbology.allCases.first(where: { "\($0)" == name }) else {
                throw ToolError.badArgument(name: "symbologies", reason: "unknown symbology '\(ToolStandard.echo(name))'")
            }
            return found
        }
    }

    private func detectTextRectangles(_ call: VisionCall) async throws -> VisionOutcome {
        var request = DetectTextRectanglesRequest(try call.revision(DetectTextRectanglesRequest.supportedRevisions))
        if let flag = call.bool("reportCharacterBoxes") { request.reportCharacterBoxes = flag }
        let observations = try await call.run(request)
        return VisionOutcome(rowsName: "boxes", rows: observations.map(Encode.textRectangle))
    }

    private func detectBarcodes(_ call: VisionCall) async throws -> VisionOutcome {
        var request = DetectBarcodesRequest(try call.revision(DetectBarcodesRequest.supportedRevisions))
        if let names = call.strings("symbologies") { request.symbologies = try Self.symbologies(names) }
        if let flag = call.bool("coalescesCompositeSymbologies") { request.coalescesCompositeSymbologies = flag }
        let observations = try await call.run(request)
        return VisionOutcome(rowsName: "codes", rows: observations.map(Encode.barcode))
    }

    private func classifyImage(_ call: VisionCall) async throws -> VisionOutcome {
        var request = ClassifyImageRequest(try call.revision(ClassifyImageRequest.supportedRevisions))
        if let action = call.cropAndScale() { request.cropAndScaleAction = action }
        let precision = call.float("minimumPrecision"), recall = call.float("forRecall")
        let minimumRecall = call.float("minimumRecall"), forPrecision = call.float("forPrecision")
        let byPrecision = precision != nil || recall != nil
        let byRecall = minimumRecall != nil || forPrecision != nil
        if byPrecision && byRecall {
            throw ToolError.badArgument(
                name: "minimumPrecision",
                reason: "give minimumPrecision with forRecall, or minimumRecall with forPrecision, not both pairs")
        }
        if byPrecision && (precision == nil || recall == nil) {
            throw ToolError.badArgument(name: "forRecall", reason: "minimumPrecision and forRecall go together")
        }
        if byRecall && (minimumRecall == nil || forPrecision == nil) {
            throw ToolError.badArgument(name: "forPrecision", reason: "minimumRecall and forPrecision go together")
        }
        var observations = try await call.run(request)
        if let precision, let recall {
            observations = observations.filter { $0.hasMinimumPrecision(precision, forRecall: recall) }
        }
        if let minimumRecall, let forPrecision {
            observations = observations.filter { $0.hasMinimumRecall(minimumRecall, forPrecision: forPrecision) }
        }
        return VisionOutcome(rowsName: "classifications", rows: observations.map(Encode.classification))
    }

    private func detectFaces(_ call: VisionCall) async throws -> VisionOutcome {
        let faces: [FaceObservation]
        switch call.string("request") ?? "faceRectangles" {
        case "faceLandmarks":
            faces = try await call.run(DetectFaceLandmarksRequest(try call.revision(DetectFaceLandmarksRequest.supportedRevisions)))
        case "faceCaptureQuality":
            faces = try await call.run(
                DetectFaceCaptureQualityRequest(try call.revision(DetectFaceCaptureQualityRequest.supportedRevisions)))
        default:
            faces = try await call.run(DetectFaceRectanglesRequest(try call.revision(DetectFaceRectanglesRequest.supportedRevisions)))
        }
        return VisionOutcome(rowsName: "faces", rows: faces.map(Encode.face))
    }

    private func detectHumans(_ call: VisionCall) async throws -> VisionOutcome {
        var request = DetectHumanRectanglesRequest(try call.revision(DetectHumanRectanglesRequest.supportedRevisions))
        if let flag = call.bool("upperBodyOnly") { request.upperBodyOnly = flag }
        return VisionOutcome(rowsName: "people", rows: try await call.run(request).map(Encode.human))
    }

    private func detectHumanPose(_ call: VisionCall) async throws -> VisionOutcome {
        switch call.string("request") ?? "bodyPose" {
        case "bodyPose3D":
            let request = DetectHumanBodyPose3DRequest(try call.revision(DetectHumanBodyPose3DRequest.supportedRevisions))
            return VisionOutcome(rowsName: "people", rows: try await call.run(request).map(Encode.bodyPose3D))
        case "handPose":
            var request = DetectHumanHandPoseRequest(try call.revision(DetectHumanHandPoseRequest.supportedRevisions))
            if let count = call.int("maximumHandCount") { request.maximumHandCount = count }
            return VisionOutcome(rowsName: "people", rows: try await call.run(request).map(Encode.handPose))
        default:
            var request = DetectHumanBodyPoseRequest(try call.revision(DetectHumanBodyPoseRequest.supportedRevisions))
            if let flag = call.bool("detectsHands") { request.detectsHands = flag }
            let hands = request.detectsHands
            return VisionOutcome(
                rowsName: "people", rows: try await call.run(request).map { Encode.bodyPose($0, hands: hands) })
        }
    }

    private func detectAnimals(_ call: VisionCall) async throws -> VisionOutcome {
        if call.string("request") == "bodyPose" {
            let request = DetectAnimalBodyPoseRequest(try call.revision(DetectAnimalBodyPoseRequest.supportedRevisions))
            return VisionOutcome(rowsName: "animals", rows: try await call.run(request).map(Encode.animalPose))
        }
        let request = RecognizeAnimalsRequest(try call.revision(RecognizeAnimalsRequest.supportedRevisions))
        return VisionOutcome(rowsName: "animals", rows: try await call.run(request).map(Encode.animal))
    }

    private func featurePrintDistance(_ call: VisionCall) async throws -> VisionOutcome {
        var request = GenerateImageFeaturePrintRequest(try call.revision(GenerateImageFeaturePrintRequest.supportedRevisions))
        if let action = call.cropAndScale() { request.cropAndScaleAction = action }
        let reference = try await call.run(request)
        var rows: [Value] = []
        for path in call.readPaths["urls"] ?? [] {
            let url = try ImageFiles.validated(URL(fileURLWithPath: path))
            let other = try await call.request(request).perform(on: url, orientation: call.orientation)
            rows.append(["url": .string(path), "name": .string(FilePath.name(path)), "distance": Encode.number(try reference.distance(to: other))])
        }
        return VisionOutcome(rowsName: "distances", rows: rows)
    }

    private func aesthetics(_ call: VisionCall) async throws -> VisionOutcome {
        var request = CalculateImageAestheticsScoresRequest(
            try call.revision(CalculateImageAestheticsScoresRequest.supportedRevisions))
        if let action = call.cropAndScale() { request.cropAndScaleAction = action }
        let result = try await call.run(request)
        return VisionOutcome(
            header: [
                "overallScore": Encode.number(result.overallScore), "isUtility": .bool(result.isUtility),
                "confidence": Encode.number(result.confidence),
            ])
    }

    private func lensSmudge(_ call: VisionCall) async throws -> VisionOutcome {
        var request = DetectLensSmudgeRequest(try call.revision(DetectLensSmudgeRequest.supportedRevisions))
        if let action = call.cropAndScale() { request.cropAndScaleAction = action }
        let result = try await call.run(request)
        return VisionOutcome(header: ["confidence": Encode.number(result.confidence)])
    }

    private func detectContours(_ call: VisionCall) async throws -> VisionOutcome {
        var request = DetectContoursRequest(try call.revision(DetectContoursRequest.supportedRevisions))
        if let value = call.float("contrastAdjustment") { request.contrastAdjustment = value }
        if let value = call.float("contrastPivot") { request.contrastPivot = value }
        if let flag = call.bool("detectsDarkOnLight") { request.detectsDarkOnLight = flag }
        if let value = call.int("maximumImageDimension") { request.maximumImageDimension = value }
        let result = try await call.run(request)
        let maxPoints = call.int("maxPointsPerContour") ?? ToolCatalog.defaultPointsPerContour
        var rows: [Value] = []
        for contour in result.topLevelContours {
            rows += try Encode.contours(contour, maxPoints: maxPoints, epsilon: call.float("polygonApproximationEpsilon"))
        }
        var notices: [String] = []
        let clipped = rows.filter { ($0.objectValue?["pointCount"]?.intValue ?? 0) > maxPoints }.count
        if clipped > 0 {
            notices.append(
                "normalizedPoints is clipped to \(maxPoints) points in \(clipped) of the \(rows.count) contours found; pointCount is the full count. Pass maxPointsPerContour (up to \(ToolCatalog.pointsPerContourRange.upperBound)) or polygonApproximationEpsilon for more or simpler points.")
        }
        return VisionOutcome(
            header: ["contourCount": .int(result.contourCount)], rowsName: "contours", rows: rows, notices: notices)
    }

    static let emptyReading = "Vision found nothing. That is its reading of the image, not proof that nothing is there."

    private func horizon(_ call: VisionCall) async throws -> VisionOutcome {
        let request = DetectHorizonRequest(try call.revision(DetectHorizonRequest.supportedRevisions))
        let result = try await call.run(request)
        return VisionOutcome(
            header: ["horizon": result.map(Encode.horizon) ?? .null],
            notices: result == nil ? [Self.emptyReading] : [])
    }
}
