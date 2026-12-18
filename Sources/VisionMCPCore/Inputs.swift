import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

extension VisionCall {

    func string(_ name: String) -> String? { arguments[name]?.stringValue }
    func bool(_ name: String) -> Bool? { arguments[name]?.boolValue }
    func int(_ name: String) -> Int? { arguments[name]?.intValue }
    func double(_ name: String) -> Double? { arguments[name]?.doubleValue }
    func float(_ name: String) -> Float? { arguments[name]?.doubleValue.map { Float($0) } }
    func object(_ name: String) -> [String: Value]? { arguments[name]?.objectValue }

    func strings(_ name: String) -> [String]? {
        arguments[name]?.arrayValue.map { $0.compactMap(\.stringValue) }
    }

    static func point(_ value: Value?) -> NormalizedPoint? {
        guard let fields = value?.objectValue, let x = fields["x"]?.doubleValue,
            let y = fields["y"]?.doubleValue
        else { return nil }
        return NormalizedPoint(x: x, y: y)
    }

    static func rect(_ value: Value?) -> NormalizedRect? {
        guard let fields = value?.objectValue, let x = fields["x"]?.doubleValue,
            let y = fields["y"]?.doubleValue, let width = fields["width"]?.doubleValue,
            let height = fields["height"]?.doubleValue
        else { return nil }
        return NormalizedRect(x: x, y: y, width: width, height: height)
    }

    var regionOfInterest: NormalizedRect? { Self.rect(arguments["regionOfInterest"]) }

    var orientation: CGImagePropertyOrientation? {
        string("orientation").flatMap(Self.orientation(named:))
    }

    static func orientation(named name: String) -> CGImagePropertyOrientation? {
        switch name {
        case "up": .up
        case "upMirrored": .upMirrored
        case "down": .down
        case "downMirrored": .downMirrored
        case "leftMirrored": .leftMirrored
        case "right": .right
        case "rightMirrored": .rightMirrored
        case "left": .left
        default: nil
        }
    }

    func cropAndScale() -> ImageCropAndScaleAction? {
        switch string("cropAndScaleAction") {
        case "centerCrop": .centerCrop
        case "scaleToFit": .scaleToFit
        case "scaleToFill": .scaleToFill
        case "scaleToFitPlus90CCWRotation": .scaleToFitPlus90CCWRotation
        case "scaleToFillPlus90CCWRotation": .scaleToFillPlus90CCWRotation
        default: nil
        }
    }

    func revision<Revision>(_ supported: [Revision]) throws -> Revision? {
        guard let asked = string("revision") else { return nil }
        guard let match = supported.first(where: { "\($0)" == asked }) else {
            throw ToolError.badArgument(
                name: "revision",
                reason: "'\(ToolStandard.echo(asked))' is not one of: " + supported.map { "\($0)" }.joined(separator: ", "))
        }
        return match
    }

    func readURL(_ name: String = "url") throws -> URL {
        guard let path = readPaths[name]?.first else { throw ToolError.missingArgument(name) }
        return URL(fileURLWithPath: path)
    }

    func imageURL(_ name: String = "url") throws -> URL {
        try ImageFiles.validated(try readURL(name))
    }

    func request<Request: ImageProcessingRequest>(_ request: Request) -> Request {
        var configured = request
        if let region = regionOfInterest { configured.regionOfInterest = region }
        return configured
    }

    func run<Request: ImageProcessingRequest>(_ request: Request, on name: String = "url") async throws
        -> Request.Result
    {
        try await self.request(request).perform(on: try imageURL(name), orientation: orientation)
    }

    func handler() throws -> ImageRequestHandler {
        ImageRequestHandler(try imageURL(), orientation: orientation)
    }
}

enum ImageFiles {
    static func validated(_ url: URL) throws -> URL {
        try FileAccess.requireReadable(url.path)
        if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType, type.conforms(to: .pdf) {
            throw ToolError.isPDF(path: url.path)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0
        else { throw ToolError.notAnImage(path: url.path) }
        return url
    }

    static func write(_ image: CGImage, to destination: String) throws {
        let data = NSMutableData()
        guard
            let target = CGImageDestinationCreateWithData(
                data, UTType.png.identifier as CFString, 1, nil)
        else { throw ToolError.visionFailure("ImageIO cannot write PNG") }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else {
            throw ToolError.visionFailure("ImageIO could not encode the PNG")
        }
        try FileAccess.createNew(destination, contents: data as Data)
    }

    static func image(from buffer: CVPixelBuffer) throws -> CGImage {
        let context = CIContext()
        guard let image = context.createCGImage(CIImage(cvPixelBuffer: buffer), from: CIImage(cvPixelBuffer: buffer).extent)
        else { throw ToolError.visionFailure("the pixel buffer could not be converted to an image") }
        return image
    }
}
