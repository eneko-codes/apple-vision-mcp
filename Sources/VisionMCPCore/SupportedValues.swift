import Foundation
import Vision

enum SupportedValues {

    static let symbologyNames = BarcodeSymbology.allCases.map { "\($0)" }

    static let requestNames = [
        "recognizeText", "recognizeDocuments", "detectTextRectangles", "detectBarcodes", "classifyImage",
        "detectFaceRectangles", "detectFaceLandmarks", "detectFaceCaptureQuality", "detectHumanRectangles",
        "detectHumanBodyPose", "detectHumanBodyPose3D", "detectHumanHandPose", "recognizeAnimals",
        "detectAnimalBodyPose", "generateImageFeaturePrint", "calculateImageAestheticsScores",
        "detectLensSmudge", "generateAttentionBasedSaliencyImage", "generateObjectnessBasedSaliencyImage",
        "detectContours", "detectRectangles", "detectDocumentSegmentation", "detectHorizon",
        "generateForegroundInstanceMask", "generatePersonInstanceMask", "generatePersonSegmentation",
        "generateIterativeSegmentation", "trackTranslationalImageRegistration",
        "trackHomographicImageRegistration", "trackOpticalFlow", "trackObject", "trackRectangle",
        "detectTrajectories",
    ]

    static func rows(request: String, recognitionLevel: String?) throws -> [Value] {
        var rows: [Value] = []
        func add(_ kind: String, _ values: [String]) {
            rows += values.map { ["kind": .string(kind), "value": .string($0)] }
        }
        func revisions<R>(_ values: [R]) { add("supportedRevisions", values.map { "\($0)" }) }

        switch request {
        case "recognizeText":
            revisions(RecognizeTextRequest.supportedRevisions)
            var instance = RecognizeTextRequest()
            if let recognitionLevel { instance.recognitionLevel = recognitionLevel == "fast" ? .fast : .accurate }
            add("supportedRecognitionLanguages", instance.supportedRecognitionLanguages.map(\.maximalIdentifier))
        case "recognizeDocuments":
            revisions(RecognizeDocumentsRequest.supportedRevisions)
            let instance = RecognizeDocumentsRequest()
            add("supportedRecognitionLanguages", instance.supportedRecognitionLanguages.map(\.maximalIdentifier))
            add("supportedBarcodeSymbologies", instance.supportedBarcodeSymbologies.map { "\($0)" })
        case "detectTextRectangles": revisions(DetectTextRectanglesRequest.supportedRevisions)
        case "detectBarcodes":
            revisions(DetectBarcodesRequest.supportedRevisions)
            add("supportedSymbologies", DetectBarcodesRequest().supportedSymbologies.map { "\($0)" })
        case "classifyImage":
            revisions(ClassifyImageRequest.supportedRevisions)
            add("supportedIdentifiers", ClassifyImageRequest().supportedIdentifiers)
        case "detectFaceRectangles": revisions(DetectFaceRectanglesRequest.supportedRevisions)
        case "detectFaceLandmarks": revisions(DetectFaceLandmarksRequest.supportedRevisions)
        case "detectFaceCaptureQuality": revisions(DetectFaceCaptureQualityRequest.supportedRevisions)
        case "detectHumanRectangles": revisions(DetectHumanRectanglesRequest.supportedRevisions)
        case "detectHumanBodyPose":
            revisions(DetectHumanBodyPoseRequest.supportedRevisions)
            let instance = DetectHumanBodyPoseRequest()
            add("supportedJointNames", instance.supportedJointNames.map(\.rawValue))
            add("supportedJointsGroupNames", instance.supportedJointsGroupNames.map(\.rawValue))
        case "detectHumanBodyPose3D":
            revisions(DetectHumanBodyPose3DRequest.supportedRevisions)
            let instance = DetectHumanBodyPose3DRequest()
            add("supportedJointNames", instance.supportedJointNames.map(\.rawValue))
            add("supportedJointsGroupNames", instance.supportedJointsGroupNames.map(\.rawValue))
        case "detectHumanHandPose":
            revisions(DetectHumanHandPoseRequest.supportedRevisions)
            let instance = DetectHumanHandPoseRequest()
            add("supportedJointNames", instance.supportedJointNames.map(\.rawValue))
            add("supportedJointsGroupNames", try instance.supportedJointsGroupNames.map(\.rawValue))
        case "recognizeAnimals":
            revisions(RecognizeAnimalsRequest.supportedRevisions)
            let instance = RecognizeAnimalsRequest()
            add("supportedAnimals", instance.supportedAnimals.map(\.rawValue))
            add("supportedIdentifiers", instance.supportedIdentifiers.map(\.rawValue))
        case "detectAnimalBodyPose":
            revisions(DetectAnimalBodyPoseRequest.supportedRevisions)
            let instance = DetectAnimalBodyPoseRequest()
            add("supportedJointNames", instance.supportedJointNames.map(\.rawValue))
            add("supportedJointsGroupNames", instance.supportedJointsGroupNames.map(\.rawValue))
        case "generateImageFeaturePrint": revisions(GenerateImageFeaturePrintRequest.supportedRevisions)
        case "calculateImageAestheticsScores": revisions(CalculateImageAestheticsScoresRequest.supportedRevisions)
        case "detectLensSmudge": revisions(DetectLensSmudgeRequest.supportedRevisions)
        case "generateAttentionBasedSaliencyImage":
            revisions(GenerateAttentionBasedSaliencyImageRequest.supportedRevisions)
        case "generateObjectnessBasedSaliencyImage":
            revisions(GenerateObjectnessBasedSaliencyImageRequest.supportedRevisions)
        case "detectContours": revisions(DetectContoursRequest.supportedRevisions)
        case "detectRectangles": revisions(DetectRectanglesRequest.supportedRevisions)
        case "detectDocumentSegmentation": revisions(DetectDocumentSegmentationRequest.supportedRevisions)
        case "detectHorizon": revisions(DetectHorizonRequest.supportedRevisions)
        case "generateForegroundInstanceMask": revisions(GenerateForegroundInstanceMaskRequest.supportedRevisions)
        case "generatePersonInstanceMask": revisions(GeneratePersonInstanceMaskRequest.supportedRevisions)
        case "generatePersonSegmentation": revisions(GeneratePersonSegmentationRequest.supportedRevisions)
        case "generateIterativeSegmentation": revisions(GenerateIterativeSegmentationRequest.supportedRevisions)
        case "trackTranslationalImageRegistration":
            revisions(TrackTranslationalImageRegistrationRequest.supportedRevisions)
        case "trackHomographicImageRegistration":
            revisions(TrackHomographicImageRegistrationRequest.supportedRevisions)
        case "trackOpticalFlow": revisions(TrackOpticalFlowRequest.supportedRevisions)
        case "trackObject": revisions(TrackObjectRequest.supportedRevisions)
        case "trackRectangle": revisions(TrackRectangleRequest.supportedRevisions)
        case "detectTrajectories": revisions(DetectTrajectoriesRequest.supportedRevisions)
        default: throw ToolError.badArgument(name: "request", reason: "unknown request")
        }
        return rows
    }
}
