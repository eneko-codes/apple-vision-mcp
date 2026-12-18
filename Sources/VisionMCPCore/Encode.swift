import CoreGraphics
import CoreMedia
import Foundation
import Vision

enum Encode {

    static func number(_ value: Float) -> Value {
        .double(Double("\(value)") ?? Double(value))
    }

    static func number(_ value: Double) -> Value { .double(value) }

    static func number(_ value: CGFloat) -> Value { .double(Double(value)) }

    static func point(_ point: NormalizedPoint) -> Value {
        ["x": number(point.x), "y": number(point.y)]
    }

    static func rect(_ rect: NormalizedRect) -> Value {
        [
            "x": number(rect.origin.x), "y": number(rect.origin.y), "width": number(rect.width),
            "height": number(rect.height),
        ]
    }

    static func corners(_ quadrilateral: some QuadrilateralProviding) -> Value {
        [
            "topLeft": point(quadrilateral.topLeft), "topRight": point(quadrilateral.topRight),
            "bottomRight": point(quadrilateral.bottomRight), "bottomLeft": point(quadrilateral.bottomLeft),
        ]
    }

    static func seconds(_ time: CMTime) -> Value {
        time.isNumeric ? .double(CMTimeGetSeconds(time)) : .null
    }

    static func timeRange(_ range: CMTimeRange?) -> Value {
        guard let range else { return .null }
        return ["start": seconds(range.start), "duration": seconds(range.duration)]
    }

    static func transform(_ transform: CGAffineTransform) -> Value {
        [
            "a": number(transform.a), "b": number(transform.b), "c": number(transform.c),
            "d": number(transform.d), "tx": number(transform.tx), "ty": number(transform.ty),
        ]
    }

    static func degrees(_ angle: Measurement<UnitAngle>) -> Value {
        number(angle.converted(to: .degrees).value)
    }

    static func codable(_ value: some Encodable) -> Value {
        guard let data = try? JSONEncoder().encode(value),
            let decoded = try? JSONDecoder().decode(Value.self, from: data)
        else { return .null }
        return decoded
    }

    static func name(_ value: Any) -> Value { .string("\(value)") }

    static func text(_ observation: RecognizedTextObservation, candidates: Int) -> Value {
        let top = observation.topCandidates(candidates)
        var fields: [String: Value] = [
            "transcript": .string(top.first?.string ?? ""), "confidence": number(observation.confidence),
            "boundingBox": rect(observation.boundingBox), "corners": corners(observation),
            "isTitle": .bool(observation.isTitle),
            "shouldWrapToNextLine": observation.shouldWrapToNextLine.map(Value.bool) ?? .null,
            "textDirection": observation.textDirection.map(name) ?? .null,
            "recognitionLanguages": .array(
                observation.recognitionLanguages.map { .string($0.maximalIdentifier) }),
        ]
        if candidates > 1 {
            fields["candidates"] = .array(
                top.map { ["string": .string($0.string), "confidence": number($0.confidence)] })
        }
        return .object(fields)
    }

    static func barcode(_ observation: BarcodeObservation) -> Value {
        [
            "symbology": name(observation.symbology),
            "payloadString": observation.payloadString.map(Value.string) ?? .null,
            "payloadData": observation.payloadData.map { .string($0.base64EncodedString()) } ?? .null,
            "supplementalPayloadString": observation.supplementalPayloadString.map(Value.string) ?? .null,
            "supplementalPayloadData":
                observation.supplementalPayloadData.map { .string($0.base64EncodedString()) } ?? .null,
            "supplementalCompositeType": observation.supplementalCompositeType.map(name) ?? .null,
            "isGS1DataCarrier": .bool(observation.isGS1DataCarrier),
            "isColorInverted": .bool(observation.isColorInverted),
            "boundingBox": rect(observation.boundingBox), "corners": corners(observation),
            "confidence": number(observation.confidence),
        ]
    }

    static func textRectangle(_ observation: TextObservation) -> Value {
        var fields: [String: Value] = [
            "boundingBox": rect(observation.boundingBox), "corners": corners(observation),
            "confidence": number(observation.confidence),
        ]
        if let characters = observation.characterBoxes {
            fields["characterBoxes"] = .array(characters.map(corners))
        }
        return .object(fields)
    }

    static func classification(_ observation: ClassificationObservation) -> Value {
        ["identifier": .string(observation.identifier), "confidence": number(observation.confidence)]
    }

    static func rectangle(_ observation: RectangleObservation) -> Value {
        [
            "boundingBox": rect(observation.boundingBox), "corners": corners(observation),
            "confidence": number(observation.confidence),
        ]
    }

    static func human(_ observation: HumanObservation) -> Value {
        [
            "boundingBox": rect(observation.boundingBox),
            "isUpperBodyOnly": .bool(observation.isUpperBodyOnly),
            "confidence": number(observation.confidence),
        ]
    }

    static func joint(_ joint: Joint) -> Value {
        [
            "name": .string(joint.jointName), "x": number(joint.location.x), "y": number(joint.location.y),
            "confidence": number(joint.confidence),
        ]
    }

    static func joints<Name: Hashable & RawRepresentable>(_ joints: [Name: Joint]) -> Value
    where Name.RawValue == String {
        .array(joints.sorted { $0.key.rawValue < $1.key.rawValue }.map { joint($0.value) })
    }

    static func bodyPose(_ observation: HumanBodyPoseObservation, hands: Bool) -> Value {
        var fields: [String: Value] = [
            "confidence": number(observation.confidence), "joints": joints(observation.allJoints()),
        ]
        if hands {
            fields["leftHand"] = observation.leftHand.map { joints($0.allJoints()) } ?? .null
            fields["rightHand"] = observation.rightHand.map { joints($0.allJoints()) } ?? .null
        }
        return .object(fields)
    }

    static func handPose(_ observation: HumanHandPoseObservation) -> Value {
        [
            "confidence": number(observation.confidence), "chirality": observation.chirality.map(name) ?? .null,
            "joints": joints(observation.allJoints()),
        ]
    }

    static func bodyPose3D(_ observation: HumanBodyPose3DObservation) -> Value {
        let joints = observation.allJoints().sorted { $0.key.rawValue < $1.key.rawValue }.map {
            (name, joint) -> Value in
            let position = joint.position.columns.3
            let inImage = observation.pointInImage(for: name)
            return [
                "name": .string(name.rawValue),
                "position": ["x": number(position.x), "y": number(position.y), "z": number(position.z)],
                "pointInImage": point(inImage),
            ]
        }
        return [
            "confidence": number(observation.confidence),
            "bodyHeight": number(observation.bodyHeight.converted(to: .meters).value),
            "heightEstimationTechnique": name(observation.heightEstimationTechnique),
            "joints": .array(joints),
        ]
    }

    static func animal(_ observation: RecognizedObjectObservation) -> Value {
        [
            "labels": .array(observation.labels.map(classification)),
            "boundingBox": rect(observation.boundingBox), "confidence": number(observation.confidence),
        ]
    }

    static func animalPose(_ observation: AnimalBodyPoseObservation) -> Value {
        ["confidence": number(observation.confidence), "joints": joints(observation.allJoints())]
    }

    static func region(_ region: FaceObservation.Landmarks2D.Region) -> Value {
        [
            "pointsClassification": name(region.pointsClassification),
            "points": .array(region.points.map(point)),
            "precisionEstimatesPerPoint":
                region.precisionEstimatesPerPoint.map { .array($0.map(number)) } ?? .null,
        ]
    }

    static func face(_ observation: FaceObservation) -> Value {
        var fields: [String: Value] = [
            "boundingBox": rect(observation.boundingBox), "confidence": number(observation.confidence),
            "roll": degrees(observation.roll), "yaw": degrees(observation.yaw),
            "pitch": degrees(observation.pitch),
        ]
        if let landmarks = observation.landmarks {
            fields["landmarks"] = [
                "allPoints": region(landmarks.allPoints), "faceContour": region(landmarks.faceContour),
                "leftEye": region(landmarks.leftEye), "rightEye": region(landmarks.rightEye),
                "leftEyebrow": region(landmarks.leftEyebrow), "rightEyebrow": region(landmarks.rightEyebrow),
                "nose": region(landmarks.nose), "noseCrest": region(landmarks.noseCrest),
                "medianLine": region(landmarks.medianLine), "outerLips": region(landmarks.outerLips),
                "innerLips": region(landmarks.innerLips), "leftPupil": region(landmarks.leftPupil),
                "rightPupil": region(landmarks.rightPupil),
            ]
        }
        if let quality = observation.captureQuality {
            fields["captureQuality"] = ["score": number(quality.score)]
        }
        return .object(fields)
    }

    static func detectedObject(_ observation: DetectedObjectObservation) -> Value {
        ["boundingBox": rect(observation.boundingBox), "confidence": number(observation.confidence)]
    }

    static func trajectory(_ observation: TrajectoryObservation) -> Value {
        [
            "detectedPoints": .array(observation.detectedPoints.map(point)),
            "projectedPoints": .array(observation.projectedPoints.map(point)),
            "equationCoefficients": .array([
                number(observation.equationCoefficients.x), number(observation.equationCoefficients.y),
                number(observation.equationCoefficients.z),
            ]),
            "movingAverageRadius": number(observation.movingAverageRadius),
            "confidence": number(observation.confidence),
        ]
    }

    static func horizon(_ observation: HorizonObservation) -> Value {
        [
            "angle": number(observation.angle.converted(to: .radians).value),
            "angleDegrees": degrees(observation.angle), "transform": transform(observation.transform),
            "confidence": number(observation.confidence),
        ]
    }

    static func contour(_ contour: ContoursObservation.Contour, maxPoints: Int) -> Value {
        let points = contour.normalizedPoints
        return [
            "indexPath": .array(contour.indexPath.map { .int($0) }), "pointCount": .int(contour.pointCount),
            "aspectRatio": number(contour.aspectRatio), "area": number(contour.calculateArea()),
            "perimeter": number(contour.calculatePerimeter()),
            "normalizedPoints": .array(
                points.prefix(maxPoints).map { ["x": number($0.x), "y": number($0.y)] }),
        ]
    }

    static func contours(_ contour: ContoursObservation.Contour, maxPoints: Int, epsilon: Float?) throws -> [Value] {
        let used = try epsilon.map { try contour.polygonApproximation(epsilon: $0) } ?? contour
        var rows = [Encode.contour(used, maxPoints: maxPoints)]
        for child in contour.childContours { rows += try contours(child, maxPoints: maxPoints, epsilon: epsilon) }
        return rows
    }
}
