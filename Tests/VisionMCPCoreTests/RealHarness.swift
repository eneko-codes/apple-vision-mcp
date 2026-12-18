import AVFoundation
import CoreGraphics
import Foundation
import Testing

@testable import VisionMCPCore

final class RealHarness: Sendable {

    let directory = Drawing.temporaryDirectory()

    deinit { try? FileManager.default.removeItem(at: directory) }

    func path(_ name: String) -> String { directory.appending(path: name).path }

    func tools() -> VisionTools { VisionTools(store: SystemVisionStore()) }

    func run(_ tool: String, _ arguments: [String: Value]) async -> ToolOutput {
        await tools().handle(ToolCall(name: tool, arguments: arguments))
    }

    func succeed(_ tool: String, _ arguments: [String: Value]) async throws -> (fields: [String: Value], text: String) {
        let output = await run(tool, arguments)
        #expect(!output.isError, "\(output.text)")
        return (try Self.json(output), output.text)
    }

    static func json(_ output: ToolOutput) throws -> [String: Value] {
        let text = output.text
        let start = try #require(text.firstIndex(of: "{"))
        let value = try JSONDecoder().decode(Value.self, from: Data(text[start...].utf8))
        return try #require(value.objectValue)
    }

    func save(_ image: CGImage, as name: String) -> String {
        Drawing.save(image, to: directory.appending(path: name))
        return path(name)
    }

    func video(frames: [CGImage], framesPerSecond: Int32, as name: String) async throws -> String {
        let url = directory.appending(path: name)
        try await Drawing.writeVideo(frames: frames, framesPerSecond: framesPerSecond, to: url)
        return url.path
    }
}

extension Drawing {

    static func writeVideo(frames: [CGImage], framesPerSecond: Int32, to url: URL) async throws {
        let width = frames[0].width, height = frames[0].height
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            ])
        writer.add(input)
        precondition(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for (index, frame) in frames.enumerated() {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = buffer!
            CVPixelBufferLockBaseAddress(pixels, [])
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(pixels), width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            precondition(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: framesPerSecond)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        precondition(writer.status == .completed, "\(String(describing: writer.error))")
    }
}
