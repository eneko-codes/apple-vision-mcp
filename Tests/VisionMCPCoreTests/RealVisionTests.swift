import CoreGraphics
import Foundation
import Testing

@testable import VisionMCPCore

@Suite("Vision on drawn images", .serialized, .needsVisionHardware)
struct RealVisionTests {

    private let harness = RealHarness()
    private var directory: URL { harness.directory }

    private func run(_ tool: String, _ arguments: [String: Value]) async -> ToolOutput {
        await harness.run(tool, arguments)
    }

    private func json(_ output: ToolOutput) throws -> [String: Value] { try RealHarness.json(output) }

    private func textPage() -> CGImage {
        let context = Drawing.canvas(1600, 1200)
        Drawing.draw("HELLO WORLD", in: context, at: CGPoint(x: 100, y: 1000), size: 80)
        Drawing.draw("Invoice REF-000123", in: context, at: CGPoint(x: 100, y: 800), size: 60)
        return context.makeImage()!
    }

    @Test("A photo stored rotated with orientation 6 reads like the upright one, with the same boxes")
    func orientation() async throws {
        let upright = textPage()
        Drawing.save(upright, to: directory.appending(path: "upright.png"))
        Drawing.save(Drawing.rotatedClockwise(upright), to: directory.appending(path: "rotated.jpg"), orientation: 6, type: .jpeg)

        func lines(_ name: String, _ extra: [String: Value] = [:]) async throws -> [[String: Value]] {
            let output = await run(
                ToolCatalog.recognizeTextName,
                ["url": .string(directory.appending(path: name).path)].merging(extra) { $1 })
            #expect(!output.isError, "\(output.text)")
            return try #require(try json(output)["lines"]?.arrayValue).compactMap(\.objectValue)
        }
        let reference = try await lines("upright.png")
        let rotated = try await lines("rotated.jpg")
        #expect(reference.map { $0["transcript"] } == [.string("HELLO WORLD"), .string("Invoice REF-000123")])
        #expect(rotated.map { $0["transcript"] } == reference.map { $0["transcript"] })
        for (left, right) in zip(reference, rotated) {
            let a = try #require(left["boundingBox"]?.objectValue), b = try #require(right["boundingBox"]?.objectValue)
            for key in ["x", "y", "width", "height"] {
                #expect(abs((a[key]?.doubleValue ?? 9) - (b[key]?.doubleValue ?? -9)) < 0.01, "\(key)")
            }
        }
        let overridden = try await lines("rotated.jpg", ["orientation": "up"])
        #expect(overridden.map { $0["boundingBox"] } != reference.map { $0["boundingBox"] })
    }

    @Test("A PDF is refused with the way to render it")
    func pdf() async throws {
        let url = directory.appending(path: "page.pdf")
        var box = CGRect(x: 0, y: 0, width: 200, height: 200)
        let context = CGContext(url as CFURL, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        let output = await run(ToolCatalog.recognizeTextName, ["url": .string(url.path)])
        #expect(output.isError && output.text.contains("pdf_render_pages"))
    }

    @Test("An image of 8,000 pixels is analysed at its own size")
    func largeImage() async throws {
        let context = Drawing.canvas(8000, 6000)
        context.draw(Drawing.qrCode("REF-000123", scale: 8), in: CGRect(x: 6200, y: 200, width: 400, height: 400))
        Drawing.save(context.makeImage()!, to: directory.appending(path: "large.png"))
        let output = await run(ToolCatalog.detectBarcodesName, ["url": .string(directory.appending(path: "large.png").path)])
        let codes = try #require(try json(output)["codes"]?.arrayValue)
        #expect(codes.first?.objectValue?["payloadString"] == .string("REF-000123"))
        #expect(codes.first?.objectValue?["symbology"] == .string("qr"))
    }

    @Test("A mask is written once and never over an existing file")
    func noOverwrite() async throws {
        let context = Drawing.canvas(800, 600, background: CGColor(gray: 0.9, alpha: 1))
        context.setFillColor(CGColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 250, y: 150, width: 300, height: 300))
        Drawing.save(context.makeImage()!, to: directory.appending(path: "square.png"))
        let arguments: [String: Value] = [
            "url": .string(directory.appending(path: "square.png").path),
            "outputURL": .string(directory.appending(path: "heat.png").path),
        ]
        let first = await run(ToolCatalog.saliencyName, arguments)
        #expect(!first.isError, "\(first.text)")
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "heat.png").path))
        let second = await run(ToolCatalog.saliencyName, arguments)
        #expect(second.isError && second.text.contains("already exists"))
    }

    @Test("The segmentation model is reported, not downloaded")
    func assets() async throws {
        let output = await run(ToolCatalog.statusName, [:])
        let status = try #require(try json(output)["segmentationAssets"]?.stringValue)
        #expect(["notReady", "downloading", "ready"].contains(status) || status.hasPrefix("error"))
    }
}
