import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Vision

/// The only file in this repository that touches the real disk.
///
/// Everything above the `VisionStore` seam is proven against an in-memory scope. This is
/// the part that cannot be, so it is kept as thin as it can be: no policy, no
/// formatting, no decisions about what is allowed — those all happen above, and by the
/// time a `ScopedPath` reaches any method here it has already passed the allow-list.
///
/// `PDFKit` appears here only as a rasterizer: a scanned PDF has no text layer, so the
/// only way Vision can read it is a bitmap of each page. This store never reads a PDF's
/// text, outline or metadata — that is `apple-pdf-mcp`'s `PDFStore`, a different
/// protocol in a different repository. See this repository's `CLAUDE.md` for why the
/// two are kept apart rather than merged for convenience.
public struct SystemVisionStore: VisionStore {

    /// Computed rather than stored: `FileManager` is not `Sendable`, so it cannot be
    /// held by a type that is. The shared instance is the only one documented as safe
    /// to use from several threads, and nothing here ever wanted a different one.
    private var fileManager: FileManager { .default }

    public init() {}

    // MARK: - Resolution

    /// Expands `~`, standardises away `.` and `..`, and resolves every symlink.
    ///
    /// A missing leaf is normal enough to tolerate — the same resolution the sibling
    /// filesystem server uses — so it walks up to the deepest ancestor that does exist,
    /// canonicalises that, and re-appends the components below it. Canonicalising only
    /// what exists is what stops a symlinked parent from hiding the real destination
    /// from the scope check.
    public func canonicalise(_ path: String) throws -> CanonicalPath {
        let expanded = (path as NSString).expandingTildeInPath
        // A relative path has no meaning here: the process's working directory is
        // whatever Claude Desktop happened to spawn it in, which is nobody's intent.
        guard expanded.hasPrefix("/") else {
            throw ToolError.badArgument(
                name: "path",
                reason: "'\(ToolStandard.echo(path))' is not absolute. Give a full path, or one starting with ~")
        }

        let standardised = URL(fileURLWithPath: expanded).standardizedFileURL
        if fileManager.fileExists(atPath: standardised.path) {
            return CanonicalPath(path: standardised.resolvingSymlinksInPath().path)
        }

        var missing: [String] = []
        var ancestor = standardised
        while ancestor.path != "/" {
            missing.append(ancestor.lastPathComponent)
            ancestor = ancestor.deletingLastPathComponent()
            if fileManager.fileExists(atPath: ancestor.path) {
                let resolved = missing.reversed().reduce(ancestor.resolvingSymlinksInPath()) {
                    $0.appendingPathComponent($1)
                }
                return CanonicalPath(path: resolved.path)
            }
        }
        return CanonicalPath(path: standardised.path)
    }

    // MARK: - Status

    public func probe(_ path: String) -> RootState {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory) else {
            return .missing
        }
        guard isDirectory.boolValue else {
            return fileManager.isReadableFile(atPath: path) ? .reachable : .notPermitted
        }
        // The only honest test of a TCC-protected folder is to open it: the path exists
        // and is perfectly visible, and the refusal only arrives on the first read.
        do {
            _ = try fileManager.contentsOfDirectory(atPath: path)
            return .reachable
        } catch {
            return Self.isPermissionError(error) ? .notPermitted : .unreadable
        }
    }

    // MARK: - Reads

    public func ocr(
        _ path: ScopedPath, pages: PageRange, languages: [String], characterBudget: Int,
        deadline: ContinuousClock.Instant
    ) async throws -> OCRContent {
        let read = try Self.eachPage(
            of: path, range: pages, deadline: deadline,
            stopWhen: { pages in pages.reduce(0) { $0 + $1.text.count } >= characterBudget }
        ) { number, image in
            guard let image else { return OCRContent.Page(number: number, lines: [], rendered: false) }
            return OCRContent.Page(number: number, lines: try Self.recogniseText(in: image, languages: languages))
        }
        return OCRContent(
            pages: read.results, source: read.source,
            recognisedLanguages: languages.isEmpty ? ["(Vision's choice)"] : languages,
            pageCount: read.pageCount, timeBudgetReached: read.timeBudgetReached)
    }

    public func barcodes(
        _ path: ScopedPath, pages: PageRange, codeBudget: Int, deadline: ContinuousClock.Instant
    ) async throws -> BarcodeContent {
        let read = try Self.eachPage(
            of: path, range: pages, deadline: deadline,
            stopWhen: { pages in pages.reduce(0) { $0 + $1.barcodes.count } >= codeBudget }
        ) { number, image in
            guard let image else {
                return BarcodeContent.Page(
                    number: number, pixelWidth: 0, pixelHeight: 0, barcodes: [], rendered: false)
            }
            return BarcodeContent.Page(
                number: number, pixelWidth: image.width, pixelHeight: image.height,
                barcodes: try Self.detectBarcodes(in: image))
        }
        return BarcodeContent(
            pages: read.results, source: read.source, pageCount: read.pageCount,
            timeBudgetReached: read.timeBudgetReached)
    }

    // MARK: - Helpers

    /// The longest side, in pixels, of any bitmap handed to Vision. A PDF page is rendered
    /// at 2x unless that would pass it, and an image frame is decoded down to it, so one
    /// huge page or photograph cannot take memory and time out of all proportion. Boxes are
    /// reported in the pixels of the bitmap Vision was given.
    static let longestSide = 4_096

    /// Loads the file as a PDF rendered page by page, or as an image whose frames are its
    /// pages (a multi-page TIFF or HEIC has several), and hands each bitmap to `body` in
    /// turn. One bitmap is alive at a time: a long scan rendered up front would hold every
    /// page in memory at once.
    ///
    /// The time is checked between pages, never inside one: a Vision request that has
    /// started cannot be interrupted from here. A call abandoned at its hard deadline is
    /// cancelled, and the loop notices at the next page.
    private static func eachPage<Result>(
        of path: ScopedPath, range: PageRange, deadline: ContinuousClock.Instant,
        stopWhen: ([Result]) -> Bool = { _ in false },
        _ body: (_ number: Int, _ image: CGImage?) throws -> Result
    ) throws -> (source: String, pageCount: Int, results: [Result], timeBudgetReached: Bool) {
        let url = URL(fileURLWithPath: path.path)
        guard FileManager.default.fileExists(atPath: path.path) else {
            throw ToolError.notFound(path: path.path)
        }
        // Opened once before decoding because ImageIO and PDFKit both answer a refused read
        // with a bare nil, which would otherwise be reported as a file they cannot decode.
        do {
            try FileHandle(forReadingFrom: url).close()
        } catch where isPermissionError(error) {
            throw ToolError.permissionDenied(path: path.path, detail: error.localizedDescription)
        }

        let source: String
        let pageCount: Int
        let bitmap: (Int) -> CGImage?
        if let document = PDFDocument(url: url), document.isLocked || document.pageCount > 0 {
            guard !document.isLocked else { throw ToolError.lockedPDF(path: path.path) }
            source = "pdf"
            pageCount = document.pageCount
            bitmap = { number in document.page(at: number - 1).flatMap { render($0) } }
        } else {
            guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil),
                CGImageSourceGetType(imageSource) != nil, CGImageSourceGetCount(imageSource) > 0
            else {
                throw ToolError.unreadableImage(path: path.path)
            }
            source = "image"
            pageCount = CGImageSourceGetCount(imageSource)
            bitmap = { number in decode(imageSource, frame: number - 1) }
        }

        var results: [Result] = []
        let last = Swift.min(range.last, pageCount)
        guard range.first <= last else { return (source, pageCount, [], false) }
        for number in range.first...last {
            try Task.checkCancellation()
            if !results.isEmpty, ContinuousClock.now >= deadline {
                return (source, pageCount, results, true)
            }
            results.append(try body(number, bitmap(number)))
            if stopWhen(results) { break }
        }
        return (source, pageCount, results, false)
    }

    /// One frame of an image, no larger than `longestSide` on its longest side. ImageIO's
    /// thumbnail is used because it decodes at the smaller size rather than decoding in
    /// full and scaling down; it never enlarges a frame that is already smaller.
    private static func decode(_ source: CGImageSource, frame: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, frame, options as CFDictionary)
    }

    /// Every symbology Vision supports, which is its default when none is named.
    private static func detectBarcodes(in image: CGImage) throws -> [BarcodeContent.Barcode] {
        let request = VNDetectBarcodesRequest()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        return (request.results ?? []).map { observation in
            let box = observation.boundingBox
            return BarcodeContent.Barcode(
                symbology: observation.symbology.rawValue.replacingOccurrences(
                    of: "VNBarcodeSymbology", with: ""),
                payload: observation.payloadStringValue,
                x: Int((box.minX * width).rounded()),
                y: Int(((1 - box.maxY) * height).rounded()),
                width: Int((box.width * width).rounded()),
                height: Int((box.height * height).rounded()))
        }
    }

    /// Renders a PDF page into a bitmap for Vision.
    ///
    /// 2× the page's own size: Vision's accuracy falls off badly below roughly 150 dpi,
    /// and a PDF page is 72 dpi by definition. A page so large that 2× would pass
    /// `longestSide` is scaled to fit it instead. Drawn onto white because a PDF page has
    /// no background of its own and text on transparency recognises poorly.
    private static func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let longest = Swift.max(bounds.width, bounds.height)
        guard longest > 0 else { return nil }
        let scale = Swift.min(2.0, CGFloat(longestSide) / longest)
        let width = Int(bounds.width * scale)
        let height = Int(bounds.height * scale)
        guard width > 0, height > 0,
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }

        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }

    private static func recogniseText(in image: CGImage, languages: [String]) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if !languages.isEmpty { request.recognitionLanguages = languages }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            return nsError.code == NSFileReadNoPermissionError
                || nsError.code == NSFileWriteNoPermissionError
        }
        if nsError.domain == NSPOSIXErrorDomain {
            return nsError.code == Int(EACCES) || nsError.code == Int(EPERM)
        }
        return false
    }
}
