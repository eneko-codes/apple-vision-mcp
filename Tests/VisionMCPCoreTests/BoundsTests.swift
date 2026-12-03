import CoreGraphics
import CoreText
import Foundation
import Synchronization
import Testing

@testable import VisionMCPCore

/// A document held in memory: `texts` is the recognised text of each page and `codes` the
/// codes found on it. It follows the real store's contract (the range is cut to the file,
/// reading stops once the text budget is reached) so that the tool layer is driven the way
/// it is driven in use, without opening a file. Everything in it is invented.
private struct ScriptedStore: VisionStore {
    var texts: [String] = []
    var codes: [[BarcodeContent.Barcode]] = []
    /// Pages that could not be turned into a bitmap.
    var unrendered: Set<Int> = []
    var pageCount: Int { Swift.max(texts.count, codes.count) }

    func canonicalise(_ path: String) throws -> CanonicalPath { CanonicalPath(path: path) }
    func probe(_ path: String) -> RootState { .reachable }

    func ocr(
        _ path: ScopedPath, pages: PageRange, languages: [String], characterBudget: Int,
        deadline: ContinuousClock.Instant
    ) async throws -> OCRContent {
        var read: [OCRContent.Page] = []
        let last = Swift.min(pages.last, texts.count)
        if pages.first <= last {
            for number in pages.first...last {
                read.append(
                    .init(
                        number: number, lines: texts[number - 1].split(separator: "\n").map(String.init),
                        rendered: !unrendered.contains(number)))
                if read.reduce(0, { $0 + $1.text.count }) >= characterBudget { break }
            }
        }
        return OCRContent(
            pages: read, source: texts.count > 1 ? "pdf" : "image",
            recognisedLanguages: languages.isEmpty ? ["(Vision's choice)"] : languages,
            pageCount: texts.count)
    }

    func barcodes(
        _ path: ScopedPath, pages: PageRange, codeBudget: Int, deadline: ContinuousClock.Instant
    ) async throws -> BarcodeContent
    {
        var read: [BarcodeContent.Page] = []
        let last = Swift.min(pages.last, codes.count)
        if pages.first <= last {
            for number in pages.first...last {
                read.append(
                    .init(
                        number: number, pixelWidth: 800, pixelHeight: 1000, barcodes: codes[number - 1],
                        rendered: !unrendered.contains(number)))
                if read.reduce(0, { $0 + $1.barcodes.count }) >= codeBudget { break }
            }
        }
        return BarcodeContent(pages: read, source: codes.count > 1 ? "pdf" : "image", pageCount: codes.count)
    }
}

/// A store that never answers, for the deadline.
private struct HangingStore: VisionStore {
    func canonicalise(_ path: String) throws -> CanonicalPath { CanonicalPath(path: path) }
    func probe(_ path: String) -> RootState { .reachable }
    func ocr(
        _ path: ScopedPath, pages: PageRange, languages: [String], characterBudget: Int,
        deadline: ContinuousClock.Instant
    ) async throws -> OCRContent {
        await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }
        throw ToolError.storeFailure("unreachable")
    }
    func barcodes(
        _ path: ScopedPath, pages: PageRange, codeBudget: Int, deadline: ContinuousClock.Instant
    ) async throws -> BarcodeContent
    {
        await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }
        throw ToolError.storeFailure("unreachable")
    }
}

/// A `ScriptedStore` that records the page ranges it was asked to read.
private final class RecordingStore: VisionStore {
    private let document: ScriptedStore
    private let asked = Mutex<[PageRange]>([])
    private let askedLanguages = Mutex<[[String]]>([])
    var ranges: [PageRange] { asked.withLock { $0 } }
    var languages: [[String]] { askedLanguages.withLock { $0 } }

    init(_ document: ScriptedStore) { self.document = document }

    func canonicalise(_ path: String) throws -> CanonicalPath { try document.canonicalise(path) }
    func probe(_ path: String) -> RootState { document.probe(path) }
    func ocr(
        _ path: ScopedPath, pages: PageRange, languages: [String], characterBudget: Int,
        deadline: ContinuousClock.Instant
    ) async throws -> OCRContent {
        asked.withLock { $0.append(pages) }
        askedLanguages.withLock { $0.append(languages) }
        return try await document.ocr(
            path, pages: pages, languages: languages, characterBudget: characterBudget, deadline: deadline)
    }
    func barcodes(
        _ path: ScopedPath, pages: PageRange, codeBudget: Int, deadline: ContinuousClock.Instant
    ) async throws -> BarcodeContent
    {
        asked.withLock { $0.append(pages) }
        return try await document.barcodes(path, pages: pages, codeBudget: codeBudget, deadline: deadline)
    }
}

/// Canonicalises as the real store does in shape: a path that is not absolute is refused.
private struct AbsoluteOnlyStore: VisionStore {
    func canonicalise(_ path: String) throws -> CanonicalPath {
        guard path.hasPrefix("/") else {
            throw ToolError.badArgument(name: "path", reason: "it is not absolute")
        }
        return CanonicalPath(path: path)
    }
    func probe(_ path: String) -> RootState { .reachable }
    func ocr(
        _ path: ScopedPath, pages: PageRange, languages: [String], characterBudget: Int,
        deadline: ContinuousClock.Instant
    ) async throws -> OCRContent {
        throw ToolError.storeFailure("not used")
    }
    func barcodes(
        _ path: ScopedPath, pages: PageRange, codeBudget: Int, deadline: ContinuousClock.Instant
    ) async throws -> BarcodeContent
    {
        throw ToolError.storeFailure("not used")
    }
}

/// The edges of the tool standard for this server's tools: each bound and one past it, the
/// text of each notice, pages that chain, the longest result, and the texts the model reads.
@Suite("Bounds")
struct BoundsTests {

    private func tools(
        _ store: any VisionStore, roots: [String] = ["/invented"],
        timeout: Duration = VisionTools.defaultTimeout,
        budget: Duration = VisionTools.defaultRecognitionBudget
    ) -> VisionTools {
        var configuration = Configuration()
        configuration.readRoots = roots
        return VisionTools(
            store: store, configuration: configuration, timeout: timeout, recognitionBudget: budget)
    }

    private func call(
        _ tool: String, _ arguments: [String: Value] = [:], store: any VisionStore,
        roots: [String] = ["/invented"], timeout: Duration = VisionTools.defaultTimeout,
        budget: Duration = VisionTools.defaultRecognitionBudget
    ) async -> ToolOutput {
        var all = arguments
        if tool != ToolCatalog.statusName, all["path"] == nil { all["path"] = "/invented/file" }
        return await tools(store, roots: roots, timeout: timeout, budget: budget).handle(
            ToolCall(name: tool, arguments: all))
    }

    /// A page of `width` characters in lines of 60, each line numbered so that a window
    /// can be told from any other.
    private static func page(_ number: Int, width: Int = 1_500) -> String {
        var text = ""
        var line = 0
        while text.count < width {
            text += "P\(number)L\(line) " + String(repeating: "x", count: 50) + "\n"
            line += 1
        }
        return String(text.prefix(width))
    }

    private static func document(pages: Int, width: Int = 1_500) -> ScriptedStore {
        ScriptedStore(texts: (1...pages).map { page($0, width: width) })
    }

    private func pageNumbers(in text: String) -> [Int] {
        text.matches(of: /── page (\d+) ──/).compactMap { Int($0.1) }
    }

    // MARK: vision_ocr pages

    @Test("A call with no optional argument returns whole pages up to about one usual page, announced first")
    func ocrDefaultPage() async throws {
        let result = await call(ToolCatalog.ocrName, store: Self.document(pages: 30))
        #expect(!result.isError)
        let shown = pageNumbers(in: result.text)
        #expect(shown == Array(1...shown.count))
        #expect(shown.count < 30)
        #expect(
            result.text.hasPrefix(
                "Pages 1–\(shown.count) of 30. Pass first_page=\(shown.count + 1) for the next pages.\n\n"))
        #expect(result.text.utf16.count <= ToolStandard.usualPage + 400)
    }

    @Test("A document that fits carries no notice")
    func ocrWholeDocument() async {
        let result = await call(ToolCatalog.ocrName, store: Self.document(pages: 3, width: 800))
        #expect(pageNumbers(in: result.text) == [1, 2, 3])
        #expect(!result.text.contains("Pages "))
        #expect(!result.text.contains("is outside"))
    }

    @Test("Following first_page from each notice reads every page once, in order")
    func ocrPagesChain() async throws {
        let store = Self.document(pages: 30)
        var seen: [Int] = []
        var next = 1
        for _ in 0..<30 {
            let result = await call(ToolCatalog.ocrName, ["first_page": .int(next)], store: store)
            let shown = pageNumbers(in: result.text)
            seen += shown
            if result.text.contains("That is all.") { break }
            next = try #require(shown.last) + 1
        }
        #expect(seen == Array(1...30))
    }

    @Test("A last_page beyond the pages one call reads is moved, and the notice says which was used")
    func ocrLastPageMoved() async {
        let store = Self.document(pages: 60, width: 10)
        let atLimit = await call(
            ToolCatalog.ocrName,
            ["last_page": .int(ToolCatalog.ocrPagesPerCall), "max_characters": .int(20_000)], store: store)
        #expect(!atLimit.text.contains("is outside"))
        #expect(pageNumbers(in: atLimit.text).count == ToolCatalog.ocrPagesPerCall)

        let past = await call(
            ToolCatalog.ocrName,
            ["last_page": .int(ToolCatalog.ocrPagesPerCall + 1), "max_characters": .int(20_000)], store: store)
        let used = ToolCatalog.ocrPagesPerCall
        #expect(past.text.contains("last_page=\(used + 1) is outside 1–\(used); \(used) was used."))
        #expect(pageNumbers(in: past.text).count == used)
        #expect(past.text.contains("Pages 1–\(used) of 60. Pass first_page=\(used + 1) for the next pages."))
    }

    @Test("A page number past the end says the file ends sooner")
    func ocrPastTheEnd() async {
        let result = await call(ToolCatalog.ocrName, ["first_page": .int(50)], store: Self.document(pages: 30))
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Pages 0 of 30: first_page=50 is past the end. That is all.\n\n"))
    }

    @Test("A first_page below 1 is moved and a last_page before first_page is refused")
    func ocrPageArguments() async {
        let store = Self.document(pages: 2, width: 100)
        let low = await call(ToolCatalog.ocrName, ["first_page": .int(0)], store: store)
        #expect(low.text.contains("first_page=0 is outside 1–\(ToolCatalog.pageNumberRange.upperBound); 1 was used."))
        let backwards = await call(
            ToolCatalog.ocrName, ["first_page": .int(5), "last_page": .int(2)], store: store)
        #expect(backwards.isError)
        #expect(backwards.text.contains("last_page"))
        #expect(backwards.text.contains("first_page"))
    }

    // MARK: vision_ocr one long page

    @Test("A page longer than max_characters is read in windows that chain and join to the page")
    func ocrWindowsChain() async throws {
        // The text as the store gives it back: lines joined, no trailing line break.
        let text = Self.page(1, width: 25_000).split(separator: "\n").joined(separator: "\n")
        let store = ScriptedStore(texts: [text, "second"])
        var joined = ""
        var offset = 0
        for _ in 0..<10 {
            let result = await call(
                ToolCatalog.ocrName,
                ["first_page": .int(1), "character_offset": .int(offset), "max_characters": .int(10_000)],
                store: store)
            #expect(!result.isError)
            #expect(result.text.utf16.count <= ToolStandard.longestResult)
            let notice = try #require(result.text.firstMatch(of: /characters (\d+)–(\d+) of (\d+)\./))
            #expect(Int(notice.1) == offset + 1)
            #expect(Int(notice.3) == text.count)
            let end = try #require(Int(notice.2))
            // The window is everything after the page's header.
            let header = try #require(result.text.range(of: "── page 1 ──\n"))
            joined += result.text[header.upperBound...]
            if result.text.contains("Pass character_offset=") { offset = end } else { break }
        }
        #expect(joined == text)
        #expect(offset == 20_000)
    }

    @Test("The window notice names the page and the first_page that reads it")
    func ocrWindowNotice() async {
        let store = ScriptedStore(texts: ["short", Self.page(2, width: 30_000)])
        let result = await call(
            ToolCatalog.ocrName,
            ["first_page": .int(2), "max_characters": .int(10_000)], store: store)
        #expect(
            result.text.contains(
                "Page 2, read with first_page=2: characters 1–10000 of 30000. Pass character_offset=10000 for the rest."))
        #expect(!result.text.contains("Pages "))
        let last = await call(
            ToolCatalog.ocrName,
            ["first_page": .int(2), "character_offset": .int(20_000), "max_characters": .int(10_000)],
            store: store)
        #expect(last.text.contains("characters 20001–30000 of 30000. That is all."))
        #expect(last.text.contains("Pages 2–2 of 2. That is all."))
        let beyond = await call(
            ToolCatalog.ocrName, ["first_page": .int(2), "character_offset": .int(40_000)], store: store)
        #expect(beyond.text.contains("character_offset=40000 is past the end. That is all."))
    }

    @Test("max_characters outside its range is moved and the result says so")
    func ocrMaxCharacters() async {
        let store = Self.document(pages: 1, width: 100)
        let upper = ToolCatalog.maxCharactersRange.upperBound
        let atMaximum = await call(ToolCatalog.ocrName, ["max_characters": .int(upper)], store: store)
        #expect(!atMaximum.text.contains("is outside"))
        let past = await call(ToolCatalog.ocrName, ["max_characters": .int(upper + 1)], store: store)
        #expect(past.text.contains("max_characters=\(upper + 1) is outside 1–\(upper); \(upper) was used."))
        let zero = await call(ToolCatalog.ocrName, ["max_characters": .int(0)], store: store)
        #expect(zero.text.contains("max_characters=0 is outside 1–\(upper); 1 was used."))
    }

    @Test("The longest window of the widest characters still fits a result without the guard")
    func ocrWidestWindow() async {
        // Each emoji is two UTF-16 units, so the longest window holds twice as many units.
        let wide = String(repeating: "😀", count: ToolCatalog.maxCharactersRange.upperBound)
        let result = await call(
            ToolCatalog.ocrName, ["max_characters": .int(ToolCatalog.maxCharactersRange.upperBound)],
            store: ScriptedStore(texts: [wide]))
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
        #expect(!result.text.hasPrefix("Cut at"))
        #expect(result.text.contains("Pass character_offset="))
    }

    @Test("character_offset and first_page are moved at their edges and the result says so")
    func ocrOffsetEdges() async {
        let store = ScriptedStore(texts: [Self.page(1, width: 500)])
        let offsetMaximum = ToolCatalog.offsetRange.upperBound
        let at = await call(ToolCatalog.ocrName, ["character_offset": .int(offsetMaximum)], store: store)
        #expect(!at.text.contains("is outside"))
        let past = await call(ToolCatalog.ocrName, ["character_offset": .int(offsetMaximum + 1)], store: store)
        #expect(past.text.contains("character_offset=\(offsetMaximum + 1) is outside 0–\(offsetMaximum); \(offsetMaximum) was used."))
        let negative = await call(ToolCatalog.ocrName, ["character_offset": .int(-1)], store: store)
        #expect(negative.text.contains("character_offset=-1 is outside 0–\(offsetMaximum); 0 was used."))

        let pageMaximum = ToolCatalog.pageNumberRange.upperBound
        let lastPage = await call(ToolCatalog.ocrName, ["first_page": .int(pageMaximum)], store: store)
        #expect(!lastPage.text.contains("is outside"))
        let beyond = await call(ToolCatalog.ocrName, ["first_page": .int(pageMaximum + 1)], store: store)
        #expect(beyond.text.contains("first_page=\(pageMaximum + 1) is outside 1–\(pageMaximum); \(pageMaximum) was used."))
    }

    // MARK: Arguments

    @Test("An argument the tool does not list is refused with the names that are allowed")
    func unknownArgumentRefused() async {
        for (tool, allowed) in [
            (ToolCatalog.statusName, "limit, offset"),
            (ToolCatalog.ocrName, "character_offset, first_page, languages, last_page, max_characters, path"),
            (ToolCatalog.barcodesName, "first_page, last_page, limit, offset, path"),
        ] {
            let result = await call(tool, ["page_size": .int(5)], store: Self.document(pages: 1))
            #expect(result.isError)
            #expect(result.text.contains("page_size"))
            #expect(result.text.contains("Allowed: \(allowed)"))
        }
    }

    @Test("A value of the wrong type is refused with the form expected")
    func wrongTypeRefused() async {
        let store = Self.document(pages: 1)
        let page = await call(ToolCatalog.ocrName, ["first_page": .string("two")], store: store)
        #expect(page.isError)
        #expect(page.text.contains("a whole number was expected"))
        let languages = await call(ToolCatalog.ocrName, ["languages": .string("es-ES")], store: store)
        #expect(languages.isError)
        #expect(languages.text.contains("an array of strings was expected"))
        let path = await call(ToolCatalog.ocrName, ["path": .int(4)], store: store)
        #expect(path.isError)
        #expect(path.text.contains("text was expected"))
    }

    @Test("An error repeats a long path only up to the echo width")
    func errorsClipWhatTheyEcho() async {
        let long = "/elsewhere/" + String(repeating: "a", count: 5_000)
        let result = await call(ToolCatalog.ocrName, ["path": .string(long)], store: Self.document(pages: 1))
        #expect(result.isError)
        #expect(result.text.utf16.count < 2_000)
        #expect(!result.text.contains(String(repeating: "a", count: ToolStandard.echoWidth + 1)))
    }

    // MARK: vision_read_barcodes

    private static func codes(_ count: Int, payloadWidth: Int = 60) -> [BarcodeContent.Barcode] {
        // Created in reverse reading order, so the tool has to sort them.
        (0..<count).reversed().map { index in
            let label = String(format: "%04d", index)
            return BarcodeContent.Barcode(
                symbology: "QR",
                payload: label + String(repeating: "p", count: payloadWidth - label.count),
                x: 10, y: 10 + index, width: 100, height: 100)
        }
    }

    private func labels(in text: String) -> [Int] {
        text.matches(of: /payload\s+(\d{4})p/).compactMap { Int($0.1) }
    }

    @Test("Codes come one page at a time, in a stated order, announced before the data")
    func barcodeDefaultPage() async {
        let store = ScriptedStore(codes: [Self.codes(120)])
        let result = await call(ToolCatalog.barcodesName, store: store)
        #expect(!result.isError)
        let limit = ToolCatalog.defaultBarcodeLimit
        #expect(
            result.text.hasPrefix("Showing 1–\(limit) of 120 codes. Pass offset=\(limit) for the next page.\n\n"))
        #expect(labels(in: result.text) == Array(0..<limit))
        #expect(result.text.utf16.count <= ToolStandard.usualPage)
    }

    @Test("Following offset from each notice reads every code once")
    func barcodePagesChain() async throws {
        let store = ScriptedStore(codes: [Self.codes(120)])
        var seen: [Int] = []
        var offset = 0
        for _ in 0..<10 {
            let result = await call(ToolCatalog.barcodesName, ["offset": .int(offset)], store: store)
            seen += labels(in: result.text)
            if result.text.contains("That is all.") { break }
            offset = seen.count
        }
        #expect(seen == Array(0..<120))
    }

    @Test("limit at its maximum is used as asked and fits a result; one past it is moved")
    func barcodeLimitEdges() async {
        let store = ScriptedStore(codes: [Self.codes(150)])
        let maximum = ToolCatalog.barcodeLimitRange.upperBound
        let at = await call(ToolCatalog.barcodesName, ["limit": .int(maximum)], store: store)
        #expect(!at.text.contains("is outside"))
        #expect(labels(in: at.text).count == maximum)
        #expect(at.text.utf16.count <= ToolStandard.longestResult)
        let past = await call(ToolCatalog.barcodesName, ["limit": .int(maximum + 1)], store: store)
        #expect(past.text.contains("limit=\(maximum + 1) is outside 1–\(maximum); \(maximum) was used."))
        let zero = await call(ToolCatalog.barcodesName, ["limit": .int(0)], store: store)
        #expect(zero.text.contains("limit=0 is outside 1–\(maximum); 1 was used."))
    }

    @Test("An offset past the end says so")
    func barcodeOffsetPastTheEnd() async {
        let store = ScriptedStore(codes: [Self.codes(5)])
        let result = await call(ToolCatalog.barcodesName, ["offset": .int(9)], store: store)
        #expect(result.text.hasPrefix("Showing 0 of 5 codes: offset=9 is past the end. That is all."))
    }

    @Test("A page of very wide payloads is halved rather than cut, and the notice stays true")
    func barcodeWidePayloads() async throws {
        let wide = (0..<100).map { index -> BarcodeContent.Barcode in
            let label = String(format: "%04d", index)
            return .init(
                symbology: "QR", payload: label + String(repeating: "p", count: 4_000), x: 1, y: index,
                width: 1, height: 1)
        }
        let result = await call(
            ToolCatalog.barcodesName, ["limit": .int(100)], store: ScriptedStore(codes: [wide]))
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
        let shown = labels(in: result.text).count
        #expect(shown < 100)
        #expect(result.text.hasPrefix("Showing 1–\(shown) of 100 codes. Pass offset=\(shown) for the next page."))
    }

    @Test("A document with more pages than one call scans says so, with the next first_page")
    func barcodePagesNotice() async {
        let store = ScriptedStore(codes: Array(repeating: [], count: 60))
        let result = await call(ToolCatalog.barcodesName, store: store)
        let limit = ToolCatalog.barcodePagesPerCall
        #expect(result.text.contains("Pages 1–\(limit) of 60. Pass first_page=\(limit + 1) for the next pages."))
        let past = await call(ToolCatalog.barcodesName, ["last_page": .int(limit + 5)], store: store)
        #expect(past.text.contains("last_page=\(limit + 5) is outside 1–\(limit); \(limit) was used."))
    }

    // MARK: vision_status

    @Test("Folders come one page at a time in the order they were configured")
    func statusPages() async {
        let roots = (0..<30).map { "/invented/root\(String(format: "%02d", $0))" }
        let first = await call(ToolCatalog.statusName, store: ScriptedStore(), roots: roots)
        let limit = ToolCatalog.defaultRootLimit
        #expect(first.text.hasPrefix("Showing 1–\(limit) of 30 read roots. Pass offset=\(limit) for the next page.\n\n"))
        #expect(first.text.contains("/invented/root00"))
        #expect(!first.text.contains("/invented/root\(limit)"))
        let second = await call(
            ToolCatalog.statusName, ["offset": .int(limit)], store: ScriptedStore(), roots: roots)
        #expect(second.text.hasPrefix("Showing \(limit + 1)–30 of 30 read roots. That is all."))
        #expect(second.text.contains("/invented/root\(limit)"))
        let whole = await call(ToolCatalog.statusName, store: ScriptedStore(), roots: ["/invented"])
        #expect(!whole.text.contains("Showing"))
    }

    @Test("limit and offset of the folder listing are held at their edges")
    func statusEdges() async {
        let roots = (0..<30).map { "/invented/root\($0)" }
        let maximum = ToolCatalog.rootLimitRange.upperBound
        let at = await call(ToolCatalog.statusName, ["limit": .int(maximum)], store: ScriptedStore(), roots: roots)
        #expect(!at.text.contains("is outside"))
        let past = await call(ToolCatalog.statusName, ["limit": .int(maximum + 1)], store: ScriptedStore(), roots: roots)
        #expect(past.text.contains("limit=\(maximum + 1) is outside 1–\(maximum); \(maximum) was used."))
        let zero = await call(ToolCatalog.statusName, ["limit": .int(0)], store: ScriptedStore(), roots: roots)
        #expect(zero.text.contains("limit=0 is outside 1–\(maximum); 1 was used."))
        let beyond = await call(ToolCatalog.statusName, ["offset": .int(99)], store: ScriptedStore(), roots: roots)
        #expect(beyond.text.contains("Showing 0 of 30 read roots: offset=99 is past the end. That is all."))
        let offsetMaximum = ToolCatalog.offsetRange.upperBound
        let negative = await call(ToolCatalog.statusName, ["offset": .int(-1)], store: ScriptedStore(), roots: roots)
        #expect(negative.text.hasPrefix("offset=-1 is outside 0–\(offsetMaximum); 0 was used.\n"))
        let pastOffset = await call(
            ToolCatalog.statusName, ["offset": .int(offsetMaximum + 1)], store: ScriptedStore(), roots: roots)
        #expect(pastOffset.text.hasPrefix("offset=\(offsetMaximum + 1) is outside 0–\(offsetMaximum); \(offsetMaximum) was used.\n"))
    }

    // MARK: Deadline

    @Test("A call that never finishes is answered with an error at its deadline", .timeLimit(.minutes(1)))
    func hardDeadline() async {
        for tool in [ToolCatalog.ocrName, ToolCatalog.barcodesName] {
            let result = await call(tool, store: HangingStore(), timeout: .milliseconds(200))
            #expect(result.isError, "\(tool)")
            #expect(result.text == ToolError.timedOut(seconds: 0).message, "\(tool)")
        }
    }

    // MARK: Refusals

    @Test("A path outside the configured folders is refused before the store reads it")
    func outOfScopeRefused() async {
        for tool in [ToolCatalog.ocrName, ToolCatalog.barcodesName] {
            let store = RecordingStore(Self.document(pages: 1))
            let result = await call(tool, ["path": .string("/elsewhere/scan.pdf")], store: store)
            #expect(result.isError)
            #expect(result.text.hasPrefix("Path '/elsewhere/scan.pdf' is outside the scope"))
            #expect(store.ranges.isEmpty, "\(tool) read a file outside the scope")
        }
    }

    @Test("With no folders configured every path is refused")
    func nothingConfiguredRefused() async {
        for tool in [ToolCatalog.ocrName, ToolCatalog.barcodesName] {
            let result = await call(tool, store: Self.document(pages: 1), roots: [])
            #expect(result.isError)
            #expect(result.text == ToolError.noReadRootsConfigured.message)
        }
    }

    @Test("A call without a path is refused")
    func missingPathRefused() async {
        for tool in [ToolCatalog.ocrName, ToolCatalog.barcodesName] {
            let result = await tools(Self.document(pages: 1)).handle(ToolCall(name: tool, arguments: [:]))
            #expect(result.isError)
            #expect(result.text == "Missing required argument 'path'.")
        }
    }

    @Test("A name that is not one of the tools is refused")
    func unknownToolRefused() async {
        let result = await tools(Self.document(pages: 1)).handle(ToolCall(name: "vision_scan"))
        #expect(result.isError)
        #expect(result.text == "'vision_scan' is not a tool of this server.")
    }

    @Test("A page that could not be rendered is named, not passed off as a page with nothing on it")
    func unrenderedPagesAreNamed() async {
        let ocr = await call(
            ToolCatalog.ocrName,
            store: ScriptedStore(texts: ["INVENTED", "", "INVENTED"], unrendered: [2]))
        #expect(ocr.text.contains("── page 2 ──\n(this page could not be rendered)\n"))
        let barcodes = await call(
            ToolCatalog.barcodesName,
            store: ScriptedStore(codes: [[], [], []], unrendered: [2]))
        #expect(barcodes.text.hasSuffix("Pages that could not be rendered: 2."))
        #expect(!barcodes.text.contains("Vision found no barcode"))
    }

    @Test("When every configured folder is unusable the error says so and points to vision_status")
    func unusableRootsRefused() async {
        let result = await call(ToolCatalog.ocrName, store: AbsoluteOnlyStore(), roots: ["Documents"])
        #expect(result.isError)
        #expect(result.text == ToolError.noUsableReadRoots(configured: 1).message)
        #expect(result.text.contains("vision_status"))
        #expect(!result.text.contains("no read roots configured"))
    }

    @Test("An error that is not the server's own is reported as a failed read, with its reason")
    func foreignErrorIsAFailedRead() async {
        struct FailingStore: VisionStore {
            func canonicalise(_ path: String) throws -> CanonicalPath { CanonicalPath(path: path) }
            func probe(_ path: String) -> RootState { .reachable }
            func ocr(
                _ path: ScopedPath, pages: PageRange, languages: [String], characterBudget: Int,
                deadline: ContinuousClock.Instant
            ) async throws -> OCRContent {
                throw NSError(domain: "Invented", code: 1, userInfo: [NSLocalizedDescriptionKey: "invented reason"])
            }
            func barcodes(
                _ path: ScopedPath, pages: PageRange, codeBudget: Int, deadline: ContinuousClock.Instant
            ) async throws -> BarcodeContent {
                throw ToolError.storeFailure("not used")
            }
        }
        let result = await call(ToolCatalog.ocrName, store: FailingStore())
        #expect(result.isError)
        #expect(result.text == "Reading the file failed: invented reason")
    }

    // MARK: vision_ocr normal result

    @Test("Recognised lines come back in order, under the page they were read from")
    func ocrNormalResult() async {
        let store = RecordingStore(
            ScriptedStore(texts: ["INVENTED LINE ONE\nINVENTED LINE TWO", "INVENTED LINE THREE"]))
        let result = await call(ToolCatalog.ocrName, ["languages": .array([" es-ES ", ""])], store: store)
        #expect(!result.isError)
        #expect(store.languages == [["es-ES"]])
        #expect(result.text.contains(/languages\s+es-ES\n/))
        #expect(
            result.text.hasSuffix(
                "── page 1 ──\nINVENTED LINE ONE\nINVENTED LINE TWO\n\n── page 2 ──\nINVENTED LINE THREE"))
        #expect(result.text.contains(/lines\s+3\n/))
    }

    @Test("character_offset returns first_page alone and reads no other page")
    func ocrOffsetReadsOnePage() async {
        let store = RecordingStore(Self.document(pages: 10, width: 100))
        let result = await call(
            ToolCatalog.ocrName, ["first_page": .int(3), "character_offset": .int(10)], store: store)
        #expect(pageNumbers(in: result.text) == [3])
        #expect(store.ranges == [PageRange(first: 3, last: 3)])
        #expect(result.text.contains("Page 3, read with first_page=3: characters 11–100 of 100. That is all."))
        #expect(result.text.contains("Pages 3–3 of 10. Pass first_page=4 for the next pages."))
    }

    // MARK: vision_read_barcodes order

    @Test("Codes are ordered by page, then top to bottom, then left to right")
    func barcodeOrder() async {
        func code(_ payload: String, x: Int, y: Int) -> BarcodeContent.Barcode {
            .init(symbology: "QR", payload: payload, x: x, y: y, width: 10, height: 10)
        }
        let store = ScriptedStore(codes: [
            [code("C", x: 50, y: 100), code("B", x: 90, y: 20), code("A", x: 10, y: 20)],
            [code("D", x: 0, y: 0)],
        ])
        let result = await call(ToolCatalog.barcodesName, store: store)
        let payloads = result.text.matches(of: /payload\s+([A-D])\n/).map { String($0.1) }
        #expect(payloads == ["A", "B", "C", "D"])
        #expect(result.text.contains("── page 2 ──"))
    }

    // MARK: vision_status

    @Test("Codes with negative coordinates still sort top to bottom")
    func barcodeOrderNegative() async {
        func code(_ payload: String, y: Int) -> BarcodeContent.Barcode {
            .init(symbology: "QR", payload: payload, x: 0, y: y, width: 10, height: 10)
        }
        let store = ScriptedStore(codes: [[code("C", y: 3), code("B", y: -1), code("A", y: -2)]])
        let result = await call(ToolCatalog.barcodesName, store: store)
        let payloads = result.text.matches(of: /payload\s+([A-C])\n/).map { String($0.1) }
        #expect(payloads == ["A", "B", "C"])
    }

    @Test("The scan stops once it knows more codes exist than the page shows, and offset reaches them all")
    func barcodeScanStopsEarly() async throws {
        let pages = (0..<10).map { page in
            (0..<30).map { index in
                BarcodeContent.Barcode(
                    symbology: "QR", payload: String(format: "%04d", page * 30 + index) + "p",
                    x: 0, y: index, width: 10, height: 10)
            }
        }
        let store = RecordingStore(ScriptedStore(codes: pages))
        let first = await call(ToolCatalog.barcodesName, store: store)
        let limit = ToolCatalog.defaultBarcodeLimit
        #expect(first.text.hasPrefix("Showing 1–\(limit) codes; more exist. Pass offset=\(limit) for the next page.\n\n"))
        #expect(!first.text.contains("Pages "))
        #expect(first.text.contains("barcodes more than \(limit)\n"))
        #expect(labels(in: first.text) == Array(0..<limit))

        var seen: [Int] = []
        var offset = 0
        for _ in 0..<20 {
            let result = await call(ToolCatalog.barcodesName, ["offset": .int(offset)], store: store)
            seen += labels(in: result.text)
            if result.text.contains("That is all.") {
                #expect(result.text.contains("Showing 276–300 of 300 codes. That is all."))
                break
            }
            offset = seen.count
        }
        #expect(seen == Array(0..<300))
    }

    @Test("A folder macOS refuses is flagged with how to grant it, and a symlinked folder shows where it lands")
    func statusGuidance() async {
        let store = StubStore(resolutions: ["/invented/link": "/private/invented/target"], state: .notPermitted)
        let result = await call(ToolCatalog.statusName, store: store, roots: ["/invented/link"])
        #expect(result.text.contains("  /invented/link — notPermitted\n      resolves to /private/invented/target\n"))
        #expect(result.text.contains("One or more roots are configured but macOS refuses them."))
        #expect(result.text.contains("removable\n  volumes or network volumes"))
        #expect(result.text.contains("needs Full\nDisk Access instead"))
        let readable = await call(ToolCatalog.statusName, store: StubStore(), roots: ["/invented"])
        #expect(!readable.text.contains("macOS refuses"))
    }

    @Test("A configured folder that is not an absolute path is reported as governing nothing")
    func statusNamesAnUnresolvableRoot() async {
        let result = await call(
            ToolCatalog.statusName, store: AbsoluteOnlyStore(), roots: ["/invented", "Documents"])
        #expect(result.text.contains("  /invented — reachable\n"))
        #expect(result.text.contains("  Documents — not an absolute path, so it governs nothing"))
    }

    @Test("The folder listing fits a usual page by default and a result at its largest")
    func statusSizes() async {
        let roots = (0..<200).map { "/invented/" + String(repeating: "f", count: 60) + "\($0)" }
        let usual = await call(ToolCatalog.statusName, store: ScriptedStore(), roots: roots)
        #expect(usual.text.utf16.count <= ToolStandard.usualPage)
        let largest = await call(
            ToolCatalog.statusName, ["limit": .int(ToolCatalog.rootLimitRange.upperBound)],
            store: ScriptedStore(), roots: roots)
        #expect(largest.text.utf16.count <= ToolStandard.longestResult)
        #expect(largest.text.hasPrefix("Showing 1–\(ToolCatalog.rootLimitRange.upperBound) of 200 read roots."))
    }

    // MARK: Texts the model reads

    @Test("No instructions or description is longer than a client reads")
    func textsFit() {
        #expect(
            ToolStandard.overlongTexts(
                instructions: VisionMCPServer.instructions, catalog: ToolCatalog.all()).isEmpty)
    }

    @Test("Every bound the texts state is the constant the code enforces")
    func statedBoundsMatch() throws {
        let ocr = try #require(ToolCatalog.all().first { $0.name == ToolCatalog.ocrName })
        let description = try #require(ocr.description)
        #expect(description.contains("\(ToolCatalog.ocrPagesPerCall) pages"))
        #expect(description.contains("\(ToolCatalog.defaultMaxCharacters) characters"))
        #expect(description.contains("\(VisionTools.defaultTimeout.components.seconds) seconds"))
        #expect(description.contains("\(VisionTools.defaultRecognitionBudget.components.seconds) seconds"))
        #expect(VisionMCPServer.instructions.contains("\(ToolCatalog.barcodePagesPerCall) pages"))
        #expect(VisionTools.defaultTimeout < ToolStandard.timeLimit)
        #expect(VisionTools.defaultRecognitionBudget < VisionTools.defaultTimeout)
        #expect(ToolCatalog.defaultMaxCharacters == ToolStandard.usualPage)

        func schemaBounds(_ tool: String, _ argument: String) throws -> (Int?, Int?, Int?) {
            let tool = try #require(ToolCatalog.all().first { $0.name == tool })
            guard case .object(let schema) = tool.inputSchema,
                case .object(let properties)? = schema["properties"],
                case .object(let property)? = properties[argument]
            else { throw ToolError.missingArgument(argument) }
            return (property["minimum"]?.intValue, property["maximum"]?.intValue, property["default"]?.intValue)
        }
        let limit = try schemaBounds(ToolCatalog.barcodesName, "limit")
        #expect(limit.0 == ToolCatalog.barcodeLimitRange.lowerBound)
        #expect(limit.1 == ToolCatalog.barcodeLimitRange.upperBound)
        #expect(limit.2 == ToolCatalog.defaultBarcodeLimit)
        let window = try schemaBounds(ToolCatalog.ocrName, "max_characters")
        #expect(window.1 == ToolCatalog.maxCharactersRange.upperBound)
        #expect(window.2 == ToolCatalog.defaultMaxCharacters)
        let roots = try schemaBounds(ToolCatalog.statusName, "limit")
        #expect(roots.1 == ToolCatalog.rootLimitRange.upperBound)
    }

    /// The README is static text, so each tool's row is held to the first paragraph of the
    /// description the server sends, figures included.
    @Test("The README describes each tool with the figures its description states")
    func readmeRowsMatchTheCatalogue() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let readme = try String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)
        for tool in ToolCatalog.all() {
            let summary = try #require(tool.description?.components(separatedBy: "\n\n").first)
            #expect(readme.contains("| `\(tool.name)` | \(summary) |"), "README row of \(tool.name)")
        }
    }

    /// The manifest cannot quote a constant, so it states no bound at all.
    @Test("The manifest states no figure the code could change")
    func manifestStatesNoFigures() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let manifest = try String(contentsOf: root.appendingPathComponent("extension/manifest.json"), encoding: .utf8)
        #expect(manifest.firstMatch(of: /\d+ (pages|seconds|characters|codes|folders)/) == nil)
    }
}

/// Real recognition over a PDF made here from nothing, inside a directory this suite
/// creates under `$TMPDIR` and removes before it returns.
@Suite("Bounds on synthetic PDFs")
struct SyntheticBoundsTests {

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "apple-vision-mcp-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// A PDF whose pages each carry one large line of text.
    private func writePDF(pages: Int, to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 600, height: 400)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for number in 1...pages {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(box)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: CTFontCreateWithName("Helvetica" as CFString, 48, nil),
                .foregroundColor: CGColor(red: 0, green: 0, blue: 0, alpha: 1),
            ]
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: "INVENTED PAGE \(number)", attributes: attributes))
            context.textPosition = CGPoint(x: 40, y: 180)
            CTLineDraw(line, context)
            context.endPDFPage()
        }
        context.closePDF()
    }

    private func configuration(_ directory: URL) -> Configuration {
        var configuration = Configuration()
        configuration.readRoots = [directory.path]
        return configuration
    }

    @Test("Recognition stops once the text budget is reached, and the result windows that page", .needsVisionHardware)
    func stopsAtTheTextBudget() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("scan.pdf")
        try writePDF(pages: 3, to: file)

        let scoped = try PathScope(configuration: configuration(directory), store: SystemVisionStore())
            .resolve(file.path)
        let content = try await SystemVisionStore().ocr(
            scoped, pages: PageRange(first: 1, last: 3), languages: [], characterBudget: 1,
            deadline: .now + .seconds(60))
        #expect(content.pages.count == 1)
        #expect(content.pageCount == 3)
        #expect(!content.timeBudgetReached)

        let result = await VisionTools(store: SystemVisionStore(), configuration: configuration(directory))
            .handle(.init(name: "vision_ocr", arguments: ["path": .string(file.path), "max_characters": .int(1)]))
        #expect(!result.isError)
        #expect(result.text.contains("Pass character_offset=1 for the rest."))
    }

    @Test("When the time budget is spent the call returns the pages read and says it is partial", .needsVisionHardware)
    func partialAtTheTimeBudget() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("scan.pdf")
        try writePDF(pages: 3, to: file)
        let tools = VisionTools(
            store: SystemVisionStore(), configuration: configuration(directory), recognitionBudget: .zero)

        let ocr = await tools.handle(.init(name: "vision_ocr", arguments: ["path": .string(file.path)]))
        #expect(!ocr.isError)
        #expect(ocr.text.contains("Partial: the time limit was reached after 1 pages. Narrow by last_page."))
        #expect(ocr.text.contains("Pages 1–1 of 3. Pass first_page=2 for the next pages."))
        #expect(ocr.text.contains("INVENTED PAGE 1"))

        let barcodes = await tools.handle(
            .init(name: "vision_read_barcodes", arguments: ["path": .string(file.path)]))
        #expect(barcodes.text.contains("Partial: the time limit was reached after 1 pages."))
        #expect(barcodes.text.contains("Pass first_page=2 for the next pages."))
    }

    @Test("A file macOS will not let this process read is refused as a permission, not as bad data")
    func unreadableFileIsAPermission() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("scan.pdf")
        try writePDF(pages: 1, to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        let tools = VisionTools(store: SystemVisionStore(), configuration: configuration(directory))

        for tool in [ToolCatalog.ocrName, ToolCatalog.barcodesName] {
            let result = await tools.handle(.init(name: tool, arguments: ["path": .string(file.path)]))
            #expect(result.isError)
            #expect(result.text.hasPrefix("macOS refused access to '"), "\(tool)")
        }
    }

    @Test("A PDF locked with a password is refused as locked")
    func lockedPDFRefused() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("locked.pdf")
        var box = CGRect(x: 0, y: 0, width: 200, height: 200)
        let options = [kCGPDFContextUserPassword: "invented", kCGPDFContextOwnerPassword: "invented"]
        let context = try #require(CGContext(file as CFURL, mediaBox: &box, options as CFDictionary))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        let tools = VisionTools(store: SystemVisionStore(), configuration: configuration(directory))

        for tool in [ToolCatalog.ocrName, ToolCatalog.barcodesName] {
            let result = await tools.handle(.init(name: tool, arguments: ["path": .string(file.path)]))
            #expect(result.isError, "\(tool)")
            #expect(result.text == ToolError.lockedPDF(path: file.resolvingSymlinksInPath().path).message, "\(tool)")
        }
    }

    @Test("A path that does not exist is refused as missing")
    func missingFileRefused() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("absent.png")
        let tools = VisionTools(store: SystemVisionStore(), configuration: configuration(directory))
        let result = await tools.handle(.init(name: "vision_read_barcodes", arguments: ["path": .string(file.path)]))
        #expect(result.isError)
        #expect(result.text.hasPrefix("Nothing exists at '"))
    }

    @Test("A page range reads exactly those pages", .needsVisionHardware)
    func readsTheRequestedPages() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("scan.pdf")
        try writePDF(pages: 3, to: file)
        let tools = VisionTools(store: SystemVisionStore(), configuration: configuration(directory))

        let result = await tools.handle(
            .init(
                name: "vision_ocr",
                arguments: ["path": .string(file.path), "first_page": .int(2), "last_page": .int(2)]))
        #expect(result.text.contains("INVENTED PAGE 2"))
        #expect(!result.text.contains("INVENTED PAGE 1"))
        #expect(!result.text.contains("INVENTED PAGE 3"))
        #expect(result.text.contains("Pages 2–2 of 3. Pass first_page=3 for the next pages."))
    }
}
