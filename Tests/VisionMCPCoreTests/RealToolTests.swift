import CoreGraphics
import Foundation
import Testing

@testable import VisionMCPCore

@Suite("Every tool on drawn images and a generated video", .serialized, .needsVisionHardware)
struct RealToolTests {

    private let harness = RealHarness()

    private func rectangleImage() -> CGImage {
        let context = Drawing.canvas(800, 600)
        context.setFillColor(CGColor(gray: 0.05, alpha: 1))
        context.fill(CGRect(x: 250, y: 200, width: 300, height: 200))
        return context.makeImage()!
    }

    private func textImage(_ lines: [String] = ["HELLO WORLD", "Invoice REF-000123"]) -> CGImage {
        let context = Drawing.canvas(1600, 1200)
        for (index, line) in lines.enumerated() {
            Drawing.draw(line, in: context, at: CGPoint(x: 100, y: 1000 - 200 * index), size: 70)
        }
        return context.makeImage()!
    }

    private func rows(_ fields: [String: Value], _ name: String) throws -> [[String: Value]] {
        try #require(fields[name]?.arrayValue).compactMap(\.objectValue)
    }

    @Test("Every line of a long page of text is reachable by following the offset the notice gives")
    func everyLineReachable() async throws {
        let lines = (0..<30).map { "Line \($0) of the long page" }
        let context = Drawing.canvas(1600, 2400)
        for (index, line) in lines.enumerated() {
            Drawing.draw(line, in: context, at: CGPoint(x: 100, y: 2300 - 70 * index), size: 40)
        }
        let image = harness.save(context.makeImage()!, as: "long.png")
        let whole = try await harness.succeed(ToolCatalog.recognizeTextName, ["url": .string(image), "limit": 100])
        let reference = try rows(whole.fields, "lines").compactMap { $0["transcript"]?.stringValue }
        #expect(reference.count == lines.count)
        #expect(Set(reference) == Set(lines))
        var collected: [String] = []
        var offset = 0
        while true {
            let page = try await harness.succeed(
                ToolCatalog.recognizeTextName, ["url": .string(image), "limit": 7, "offset": .int(offset)])
            let shown = try rows(page.fields, "lines").compactMap { $0["transcript"]?.stringValue }
            collected += shown
            guard page.text.contains("Pass offset=\(offset + shown.count) for the next page.") else { break }
            offset += shown.count
        }
        #expect(collected == reference)
    }

    @Test("Supported values list a request's revisions and languages, and paging walks all of them")
    func supportedValues() async throws {
        let all = try await harness.succeed(
            ToolCatalog.listSupportedValuesName, ["request": "recognizeText", "limit": 100])
        let kinds = Set(try rows(all.fields, "rows").compactMap { $0["kind"]?.stringValue })
        #expect(kinds == ["supportedRevisions", "supportedRecognitionLanguages"])
        let first = try await harness.succeed(
            ToolCatalog.listSupportedValuesName, ["request": "recognizeText", "limit": 1])
        #expect(first.text.contains("Pass offset=1 for the next page"))
        let second = try await harness.succeed(
            ToolCatalog.listSupportedValuesName, ["request": "recognizeText", "limit": 1, "offset": 1])
        #expect(try rows(second.fields, "rows") == Array(try rows(all.fields, "rows").dropFirst().prefix(1)))
        let barcodes = try await harness.succeed(ToolCatalog.listSupportedValuesName, ["request": "detectBarcodes"])
        #expect(try rows(barcodes.fields, "rows").contains { $0["value"] == "qr" })
        let refused = await harness.run(ToolCatalog.listSupportedValuesName, ["request": "faceRecognition"])
        #expect(refused.isError && refused.text.contains("recognizeText"))
        let missing = await harness.run(ToolCatalog.listSupportedValuesName, [:])
        #expect(missing.text.contains("Missing required argument 'request'"))
    }

    @Test("Every request the tool lists reports its revisions")
    func everySupportedRequest() async throws {
        for name in SupportedValues.requestNames {
            let result = try await harness.succeed(ToolCatalog.listSupportedValuesName, ["request": .string(name), "limit": 100])
            #expect(
                try rows(result.fields, "rows").contains { $0["kind"] == "supportedRevisions" }, "\(name)")
        }
    }

    @Test("Classification returns identifiers, and the precision and recall pairs are enforced")
    func classify() async throws {
        let image = harness.save(textImage(), as: "text.png")
        let all = try await harness.succeed(ToolCatalog.classifyImageName, ["url": .string(image), "limit": 100])
        let classes = try rows(all.fields, "classifications")
        #expect(!classes.isEmpty)
        #expect(classes.allSatisfy { $0["identifier"]?.stringValue?.isEmpty == false && $0["confidence"]?.doubleValue != nil })
        let strict = try await harness.succeed(
            ToolCatalog.classifyImageName,
            ["url": .string(image), "minimumPrecision": 1.0, "forRecall": 1.0, "limit": 100])
        let kept = try rows(strict.fields, "classifications")
        #expect(kept.count <= classes.count)
        for refused in [
            ["minimumPrecision": 0.5], ["forRecall": 0.5], ["minimumRecall": 0.5], ["forPrecision": 0.5],
            ["minimumPrecision": 0.5, "forRecall": 0.5, "minimumRecall": 0.5, "forPrecision": 0.5],
        ] as [[String: Value]] {
            let output = await harness.run(ToolCatalog.classifyImageName, refused.merging(["url": .string(image)]) { $1 })
            #expect(output.isError, "\(refused)")
        }
        let outside = await harness.run(ToolCatalog.classifyImageName, ["url": .string(image), "minimumPrecision": 2.0, "forRecall": 0.5])
        #expect(outside.text.contains("minimumPrecision=2.0 is outside"))
    }

    @Test("Faces, people, hands and animals are not found in a drawing, and every request variant runs")
    func livingThings() async throws {
        let image = harness.save(rectangleImage(), as: "shape.png")
        let url: Value = .string(image)
        let runs: [(String, [String: Value])] = [
            (ToolCatalog.detectHumansName, [:]),
            (ToolCatalog.detectHumansName, ["upperBodyOnly": false]),
            (ToolCatalog.detectHumanPoseName, [:]),
            (ToolCatalog.detectHumanPoseName, ["request": "bodyPose3D"]),
            (ToolCatalog.detectHumanPoseName, ["request": "handPose", "maximumHandCount": 2]),
            (ToolCatalog.detectAnimalsName, [:]),
            (ToolCatalog.detectAnimalsName, ["request": "bodyPose"]),
            (ToolCatalog.detectFacesName, [:]),
            (ToolCatalog.detectFacesName, ["request": "faceLandmarks"]),
            (ToolCatalog.detectFacesName, ["request": "faceCaptureQuality"]),
        ]
        for (tool, extra) in runs {
            let output = await harness.run(tool, extra.merging(["url": url]) { $1 })
            #expect(!output.isError, "\(tool) \(extra): \(output.text)")
            #expect(output.text.contains("not proof that none are in it"), "\(tool) \(extra)")
        }
        let tooMany = await harness.run(
            ToolCatalog.detectHumanPoseName, ["url": url, "request": "handPose", "maximumHandCount": 99])
        #expect(tooMany.text.contains("maximumHandCount=99 is outside 1–6; 6 was used."))
        let wrong = await harness.run(ToolCatalog.detectAnimalsName, ["url": url, "request": "faceRectangles"])
        #expect(wrong.isError && wrong.text.contains("recognizeAnimals, bodyPose"))
    }

    @Test("Contours of a drawn rectangle, clipped to maxPointsPerContour with the full count kept")
    func contours() async throws {
        let image = harness.save(rectangleImage(), as: "shape.png")
        let clipped = try await harness.succeed(
            ToolCatalog.contoursName, ["url": .string(image), "maxPointsPerContour": 3])
        #expect((clipped.fields["contourCount"]?.intValue ?? 0) >= 1)
        let contour = try #require(try rows(clipped.fields, "contours").first)
        #expect((contour["pointCount"]?.intValue ?? 0) > 3)
        #expect(contour["normalizedPoints"]?.arrayValue?.count == 3)
        #expect(clipped.text.contains("normalizedPoints is clipped to 3 points"))
        let simple = try await harness.succeed(
            ToolCatalog.contoursName, ["url": .string(image), "polygonApproximationEpsilon": 0.1])
        let approximated = try #require(try rows(simple.fields, "contours").first)
        #expect((approximated["pointCount"]?.intValue ?? .max) < (contour["pointCount"]?.intValue ?? 0))
        let high = await harness.run(ToolCatalog.contoursName, ["url": .string(image), "maxPointsPerContour": 5000])
        #expect(high.text.contains("maxPointsPerContour=5000 is outside 1–1000; 1000 was used."))
        let epsilon = await harness.run(ToolCatalog.contoursName, ["url": .string(image), "polygonApproximationEpsilon": 2.0])
        #expect(epsilon.text.contains("polygonApproximationEpsilon=2.0 is outside"))
    }

    @Test("A drawn rectangle is found, and a document mask is written once")
    func rectangles() async throws {
        let image = harness.save(rectangleImage(), as: "shape.png")
        let found = try await harness.succeed(
            ToolCatalog.rectanglesName, ["url": .string(image), "minimumConfidence": 0.1])
        let box = try #require(try rows(found.fields, "rectangles").first)
        #expect(box["corners"] == nil)
        let withCorners = try await harness.succeed(
            ToolCatalog.rectanglesName, ["url": .string(image), "minimumConfidence": 0.1, "includeCorners": true])
        #expect(try rows(withCorners.fields, "rectangles").first?["corners"]?.objectValue?.count == 4)
        let refused = await harness.run(
            ToolCatalog.rectanglesName, ["url": .string(image), "outputURL": .string(harness.path("never.png"))])
        #expect(refused.isError && refused.text.contains("only the documentSegmentation request"))
        #expect(!FileManager.default.fileExists(atPath: harness.path("never.png")))
        let page = Drawing.canvas(900, 1100, background: CGColor(gray: 0.25, alpha: 1))
        page.setFillColor(CGColor(gray: 0.97, alpha: 1))
        page.fill(CGRect(x: 120, y: 150, width: 660, height: 850))
        for line in 0..<12 {
            Drawing.draw("Line \(line) of the page", in: page, at: CGPoint(x: 170, y: 920 - 60 * line), size: 34)
        }
        let sheet = harness.save(page.makeImage()!, as: "sheet.png")
        let target = harness.path("document-mask.png")
        let segmented = try await harness.succeed(
            ToolCatalog.rectanglesName,
            ["url": .string(sheet), "request": "documentSegmentation", "outputURL": .string(target)])
        let mask = segmented.fields["globalSegmentationMask"]?.objectValue
        #expect(mask?["outputURL"]?.stringValue == target)
        #expect(FileManager.default.fileExists(atPath: target))
        let again = await harness.run(
            ToolCatalog.rectanglesName,
            ["url": .string(sheet), "request": "documentSegmentation", "outputURL": .string(target)])
        #expect(again.isError && again.text.contains("already exists"))
        let none = harness.path("none.png")
        let empty = try await harness.succeed(
            ToolCatalog.rectanglesName,
            ["url": .string(image), "request": "documentSegmentation", "outputURL": .string(none)])
        #expect(empty.fields["globalSegmentationMask"] == .null)
        #expect(empty.text.contains("Nothing was written to outputURL."))
        #expect(!FileManager.default.fileExists(atPath: none))
        let bound = await harness.run(ToolCatalog.rectanglesName, ["url": .string(image), "maximumObservations": 5000])
        #expect(bound.text.contains("maximumObservations=5000 is outside 0–1000; 1000 was used."))
    }

    @Test("Text rectangles locate text without reading it, and character boxes are opt-in")
    func textRectangles() async throws {
        let image = harness.save(textImage(), as: "text.png")
        let plain = try await harness.succeed(ToolCatalog.detectTextRectanglesName, ["url": .string(image)])
        let boxes = try rows(plain.fields, "boxes")
        #expect(!boxes.isEmpty)
        #expect(boxes.allSatisfy { $0["characterBoxes"] == nil && $0["transcript"] == nil })
        let characters = try await harness.succeed(
            ToolCatalog.detectTextRectanglesName, ["url": .string(image), "reportCharacterBoxes": true])
        #expect(try rows(characters.fields, "boxes").contains { ($0["characterBoxes"]?.arrayValue?.count ?? 0) > 0 })
    }

    @Test("Identical images are at distance zero, a different one is further, and the list is bounded")
    func featurePrint() async throws {
        let text = harness.save(textImage(), as: "text.png")
        let copy = harness.save(textImage(), as: "copy.png")
        let shape = harness.save(rectangleImage(), as: "shape.png")
        let result = try await harness.succeed(
            ToolCatalog.featurePrintDistanceName, ["url": .string(text), "urls": [.string(copy), .string(shape)]])
        let distances = try rows(result.fields, "distances")
        #expect(distances.map { $0["url"]?.stringValue } == [copy, shape])
        let same = try #require(distances[0]["distance"]?.doubleValue)
        let different = try #require(distances[1]["distance"]?.doubleValue)
        #expect(same < 0.01)
        #expect(different > same)
        let none = await harness.run(ToolCatalog.featurePrintDistanceName, ["url": .string(text), "urls": []])
        #expect(none.isError && none.text.contains("at least 1"))
        let many = await harness.run(
            ToolCatalog.featurePrintDistanceName,
            ["url": .string(text), "urls": .array(Array(repeating: .string(copy), count: 51))])
        #expect(many.isError && many.text.contains("at most 50"))
        #expect(distances.map { $0["name"]?.stringValue } == ["copy.png", "shape.png"])
        let absent = await harness.run(
            ToolCatalog.featurePrintDistanceName, ["url": .string(text), "urls": [.string(harness.path("absent.png"))]])
        #expect(absent.isError && absent.text.contains("Nothing exists at"))
    }

    @Test("Registration finds the shift between two drawn images, in each of its three forms")
    func registration() async throws {
        func scene(shift: CGFloat) -> CGImage {
            let context = Drawing.canvas(800, 600)
            context.setFillColor(CGColor(gray: 0.1, alpha: 1))
            context.fill(CGRect(x: 100 + shift, y: 100, width: 200, height: 150))
            context.setFillColor(CGColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1))
            context.fillEllipse(in: CGRect(x: 450 + shift, y: 300, width: 180, height: 180))
            Drawing.draw("REGISTER", in: context, at: CGPoint(x: 120 + shift, y: 500), size: 60)
            return context.makeImage()!
        }
        let source = harness.save(scene(shift: 0), as: "source.png")
        let target = harness.save(scene(shift: 30), as: "target.png")
        let arguments: [String: Value] = ["sourceURL": .string(source), "targetURL": .string(target)]
        let translational = try await harness.succeed(ToolCatalog.registerImagesName, arguments)
        let transform = try #require(translational.fields["alignmentTransform"]?.objectValue)
        #expect(abs(abs(try #require(transform["tx"]?.doubleValue)) - 30) < 3)
        let homographic = try await harness.succeed(
            ToolCatalog.registerImagesName, arguments.merging(["request": "homographic"]) { $1 })
        #expect(homographic.fields["warpTransform"]?.arrayValue?.count == 3)
        let flow = try await harness.succeed(
            ToolCatalog.registerImagesName,
            arguments.merging(["request": "opticalFlow", "points": [["x": 0.25, "y": 0.29]]]) { $1 })
        let point = try #require(try rows(flow.fields, "flow").first)
        let horizontal = try #require(point["dx"]?.doubleValue), vertical = try #require(point["dy"]?.doubleValue)
        #expect(abs(horizontal) > 5 && abs(vertical) < abs(horizontal) / 4)
        let still = try await harness.succeed(
            ToolCatalog.registerImagesName,
            ["sourceURL": .string(source), "targetURL": .string(source), "request": "opticalFlow",
             "points": [["x": 0.25, "y": 0.29]]])
        let stillPoint = try #require(try rows(still.fields, "flow").first)
        #expect(abs(try #require(stillPoint["dx"]?.doubleValue)) < 1)
        let unequal = harness.save(Drawing.canvas(400, 300).makeImage()!, as: "small.png")
        let mismatch = await harness.run(
            ToolCatalog.registerImagesName,
            ["sourceURL": .string(source), "targetURL": .string(unequal), "request": "opticalFlow"])
        #expect(mismatch.isError)
        let none = await harness.run(
            ToolCatalog.registerImagesName, arguments.merging(["request": "opticalFlow", "points": []]) { $1 })
        #expect(none.isError && none.text.contains("at least 1"))
    }

    @Test("Aesthetics, lens smudge and horizon answer within their documented ranges")
    func scores() async throws {
        let image = harness.save(rectangleImage(), as: "shape.png")
        let aesthetics = try await harness.succeed(ToolCatalog.aestheticsName, ["url": .string(image)])
        let score = try #require(aesthetics.fields["overallScore"]?.doubleValue)
        #expect((-1.0...1.0).contains(score))
        #expect(aesthetics.fields["isUtility"]?.boolValue != nil)
        let smudge = try await harness.succeed(ToolCatalog.lensSmudgeName, ["url": .string(image)])
        #expect((0.0...1.0).contains(try #require(smudge.fields["confidence"]?.doubleValue)))
        let horizon = try await harness.succeed(ToolCatalog.horizonName, ["url": .string(image)])
        #expect(horizon.fields.keys.contains("horizon"))
        let action = await harness.run(
            ToolCatalog.aestheticsName, ["url": .string(image), "cropAndScaleAction": "stretch"])
        #expect(action.isError && action.text.contains("centerCrop"))
    }

    @Test("Documents come back as elements with their text, and a bad option is refused before Vision runs")
    func documents() async throws {
        let image = harness.save(textImage(["Quarterly report", "Total: 42 EUR"]), as: "report.png")
        let result = try await harness.succeed(ToolCatalog.recognizeDocumentsName, ["url": .string(image)])
        let elements = try rows(result.fields, "elements")
        #expect(elements.allSatisfy { $0["kind"] != nil && $0["document"] == 0 })
        let text = elements.compactMap { $0["text"]?.stringValue }.joined(separator: " ")
        #expect(text.contains("Quarterly report"))
        let refused = await harness.run(
            ToolCatalog.recognizeDocumentsName,
            ["url": .string(image), "barcodeDetectionOptions": ["symbologies": ["notASymbology"]]])
        #expect(refused.isError && refused.text.contains("notASymbology"))
    }

    @Test("A foreground mask is written once, and an instance Vision did not find is refused")
    func masks() async throws {
        let image = harness.save(rectangleImage(), as: "shape.png")
        let first = try await harness.succeed(
            ToolCatalog.maskName, ["url": .string(image), "outputURL": .string(harness.path("mask.png"))])
        let all = first.fields["allInstances"]?.arrayValue ?? []
        if all.isEmpty {
            #expect(!FileManager.default.fileExists(atPath: harness.path("mask.png")))
            #expect(first.text.contains("Nothing was written to outputURL"))
        } else {
            #expect(first.fields["outputURL"]?.stringValue == harness.path("mask.png"))
            #expect(FileManager.default.fileExists(atPath: harness.path("mask.png")))
            let missing = await harness.run(
                ToolCatalog.maskName, ["url": .string(image), "instances": [4000]])
            #expect(missing.isError && missing.text.contains("is not an instance Vision found"))
        }
        let person = try await harness.succeed(
            ToolCatalog.maskName,
            ["url": .string(image), "request": "personSegmentation", "qualityLevel": "fast",
             "outputURL": .string(harness.path("person.png"))])
        #expect(person.fields["outputURL"]?.stringValue == harness.path("person.png"))
        #expect(FileManager.default.fileExists(atPath: harness.path("person.png")))
        let again = await harness.run(
            ToolCatalog.maskName,
            ["url": .string(image), "request": "personSegmentation", "outputURL": .string(harness.path("person.png"))])
        #expect(again.isError && again.text.contains("already exists"))
    }

    @Test("Segmenting an object is refused without exactly one seed, and without the model it names the way to get it")
    func segmentation() async throws {
        let image = harness.save(rectangleImage(), as: "shape.png")
        let none = await harness.run(ToolCatalog.segmentObjectName, ["url": .string(image)])
        #expect(none.isError && none.text.contains("exactly one of seedPoint"))
        let two = await harness.run(
            ToolCatalog.segmentObjectName,
            ["url": .string(image), "seedPoint": ["x": 0.5, "y": 0.5], "seedBox": ["x": 0.1, "y": 0.1, "width": 0.5, "height": 0.5]])
        #expect(two.isError && two.text.contains("exactly one of seedPoint"))
        let box = await harness.run(
            ToolCatalog.segmentObjectName,
            ["url": .string(image), "seedBox": ["x": 0.1, "y": 0.1, "width": 0.5, "height": 0.5],
             "includedPoints": .array(Array(repeating: ["x": 0.2, "y": 0.2], count: 12))])
        #expect(box.isError && box.text.contains("exceed the 11"))
        let status = try await harness.succeed(ToolCatalog.statusName, [:])
        if status.fields["segmentationAssets"]?.stringValue != "ready" {
            let withoutModel = await harness.run(
                ToolCatalog.segmentObjectName, ["url": .string(image), "seedPoint": ["x": 0.5, "y": 0.5]])
            #expect(withoutModel.isError && withoutModel.text.contains("downloadAssets=true"))
        }
    }

    @Test("Core ML refuses what is not a compiled model before reading it")
    func coreML() async throws {
        let image = harness.save(rectangleImage(), as: "shape.png")
        let notCompiled = harness.path("model.mlmodel")
        try Data("not a model".utf8).write(to: URL(fileURLWithPath: notCompiled))
        let wrong = await harness.run(ToolCatalog.coreMLName, ["url": .string(image), "model": .string(notCompiled)])
        #expect(wrong.isError && wrong.text.contains(".mlmodelc"))
        let missing = await harness.run(
            ToolCatalog.coreMLName, ["url": .string(image), "model": .string(harness.path("absent.mlmodelc"))])
        #expect(missing.isError && missing.text.contains("Nothing exists at"))
        let existing = harness.path("taken.png")
        try Data().write(to: URL(fileURLWithPath: existing))
        let taken = await harness.run(
            ToolCatalog.coreMLName,
            ["url": .string(image), "model": .string(harness.path("absent.mlmodelc")), "outputURL": .string(existing)])
        #expect(taken.isError && taken.text.contains("already exists"))
        let empty = harness.path("empty.mlmodelc")
        try FileManager.default.createDirectory(atPath: empty, withIntermediateDirectories: true)
        let broken = await harness.run(ToolCatalog.coreMLName, ["url": .string(image), "model": .string(empty)])
        #expect(broken.isError && broken.text.contains("Vision returned an error"))
    }
}
