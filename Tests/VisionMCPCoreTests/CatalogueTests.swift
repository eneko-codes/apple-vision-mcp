import Foundation
import Testing

@testable import VisionMCPCore

@Suite("Catalogue")
struct CatalogueTests {

    @Test("The server offers the 23 tools of the specification, each once")
    func tools() {
        let names = ToolCatalog.all().map(\.name)
        #expect(names.count == 23)
        #expect(Set(names).count == 23)
        #expect(names.allSatisfy { $0.hasPrefix("vision_") })
        for tool in ToolCatalog.all() {
            #expect(tool.description?.isEmpty == false)
            #expect(tool.title?.isEmpty == false)
        }
    }

    @Test("Instructions and descriptions are within the longest a client reads")
    func lengths() {
        #expect(ToolStandard.overlongTexts(instructions: VisionMCPServer.instructions, catalog: ToolCatalog.all()).isEmpty)
    }

    @Test("No property declares a union type and every object refuses unknown members")
    func schemas() {
        for tool in ToolCatalog.all() {
            guard case .object(let schema) = tool.inputSchema, case .object(let properties)? = schema["properties"]
            else {
                Issue.record("\(tool.name) has no properties")
                continue
            }
            #expect(schema["additionalProperties"] == .bool(false))
            for (name, definition) in properties {
                guard case .object(let fields) = definition else { continue }
                if case .array = fields["type"] { Issue.record("\(tool.name).\(name) declares a union type") }
            }
        }
    }

    @Test("Every tool declares its effect and object, and the hints agree with the effect")
    func declarations() {
        for tool in ToolCatalog.all() {
            #expect(!tool.objectKind.isEmpty, "\(tool.name)")
            #expect(tool.annotations.readOnlyHint == (tool.effect == .read), "\(tool.name)")
            #expect(tool.annotations.destructiveHint == false, "\(tool.name) only ever creates a new file")
            #expect(tool.annotations.openWorldHint == (tool.name == ToolCatalog.segmentObjectName), "\(tool.name)")
            #expect((tool.unconfirmedBecause != nil) == (tool.name == ToolCatalog.segmentObjectName), "\(tool.name)")
            #expect(!tool.effect.isWrittenBeforeActing)
        }
    }

    @Test("Each description is a Does paragraph, a Returns paragraph and at most a Refuses paragraph, within the limit")
    func descriptionParts() {
        for tool in ToolCatalog.all() {
            let paragraphs = (tool.description ?? "").components(separatedBy: "\n\n")
            #expect((2...3).contains(paragraphs.count), "\(tool.name)")
            #expect(paragraphs.dropFirst().first?.hasPrefix("Returns") == true, "\(tool.name)")
            if paragraphs.count == 3 { #expect(paragraphs[2].hasPrefix("Refuses"), "\(tool.name)") }
            #expect((tool.description ?? "").utf16.count <= ToolStandard.longestDescription, "\(tool.name)")
        }
    }

    @Test("Every argument, nested members and list items included, is described")
    func everyArgumentDescribed() {
        func undescribed(_ schema: Value, path: String) -> [String] {
            guard case .object(let fields) = schema else { return [] }
            var found: [String] = []
            if case .object(let properties)? = fields["properties"] {
                for (name, member) in properties {
                    if member.objectValue?["description"]?.stringValue?.isEmpty != false { found.append("\(path)\(name)") }
                    found += undescribed(member, path: "\(path)\(name).")
                }
            }
            if let items = fields["items"] {
                if items.objectValue?["description"]?.stringValue?.isEmpty != false { found.append("\(path)[]") }
                found += undescribed(items, path: "\(path)[].")
            }
            return found
        }
        for tool in ToolCatalog.all() {
            #expect(undescribed(tool.inputSchema, path: "").isEmpty, "\(tool.name): \(undescribed(tool.inputSchema, path: ""))")
        }
    }

    @Test("No text, schema or script still speaks of folder lists to configure")
    func noFolderSettings() throws {
        let texts = ToolCatalog.all().map { ($0.description ?? "") + "\($0.inputSchema)" } + [VisionMCPServer.instructions]
        for text in texts {
            for word in ["read_roots", "write_roots", "read roots", "write roots", "configured folders", "Folders Claude may"] {
                #expect(!text.contains(word), "\(word)")
            }
        }
    }

    @Test("Every path argument is in its tool's schema, and the file writers say so")
    func pathArguments() {
        let tools = Dictionary(uniqueKeysWithValues: ToolCatalog.all().map { ($0.name, $0) })
        for (name, arguments) in ToolCatalog.pathArguments {
            guard let tool = tools[name], case .object(let schema) = tool.inputSchema,
                case .object(let properties)? = schema["properties"]
            else {
                Issue.record("\(name) is not a tool")
                continue
            }
            for (argument, kind) in arguments {
                #expect(properties[argument] != nil, "\(name).\(argument)")
                if kind == .write { #expect(tool.effect == .create, "\(name) creates a file") }
            }
        }
    }

    @Test("A tool that does not write is a read, and the schema bounds match the constants")
    func readOnlyAndBounds() throws {
        for tool in ToolCatalog.all() where !ToolCatalog.pathArguments[tool.name, default: [:]].values.contains(.write) {
            #expect(tool.effect == .read, "\(tool.name)")
        }
        let recognise = try #require(ToolCatalog.all().first { $0.name == ToolCatalog.recognizeTextName })
        guard case .object(let schema) = recognise.inputSchema, case .object(let properties)? = schema["properties"],
            case .object(let limit)? = properties["limit"]
        else {
            Issue.record("no limit")
            return
        }
        #expect(limit["maximum"] == .int(ToolCatalog.limitRange.upperBound))
        #expect(limit["default"] == .int(ToolCatalog.limit(for: ToolCatalog.recognizeTextName)))
    }
}

@Suite("Paging and bounds in the schemas")
struct PagingSchemaTests {

    private func properties(_ tool: Tool) -> [String: Value] {
        guard case .object(let schema) = tool.inputSchema, case .object(let properties)? = schema["properties"]
        else { return [:] }
        return properties
    }

    @Test("A tool lists limit and offset together or neither")
    func pairs() {
        for tool in ToolCatalog.all() {
            let names = properties(tool)
            #expect((names["limit"] == nil) == (names["offset"] == nil), "\(tool.name)")
        }
    }

    @Test("Every tool that returns rows can be paged")
    func rowTools() {
        let unpaged: Set = [
            ToolCatalog.statusName, ToolCatalog.aestheticsName, ToolCatalog.lensSmudgeName, ToolCatalog.horizonName,
            ToolCatalog.maskName, ToolCatalog.segmentObjectName,
        ]
        for tool in ToolCatalog.all() where !unpaged.contains(tool.name) {
            #expect(properties(tool)["limit"] != nil, "\(tool.name)")
        }
    }

    @Test("Each page default and maximum fit the longest result for ordinary rows")
    func defaults() {
        for tool in ToolCatalog.all() {
            let limit = ToolCatalog.limit(for: tool.name)
            #expect(ToolCatalog.limitRange.contains(limit))
        }
        #expect(ToolCatalog.limitRange == 1...100)
        #expect(ToolCatalog.offsetRange.lowerBound == 0)
    }

    @Test("The description names the page size the code enforces")
    func pageSizeInDescription() throws {
        let tool = try #require(ToolCatalog.all().first { $0.name == ToolCatalog.detectBarcodesName })
        #expect(tool.description?.contains("A page holds \(ToolCatalog.defaultLimit) rows") == true)
    }

    @Test("The error that sends the model away from a PDF names pdf_render_pages of apple-pdf-mcp")
    func pdfToolName() {
        let text = ToolError.isPDF(path: "/x.pdf").message
        #expect(text.contains("pdf_render_pages"))
        #expect(!text.contains("pdf_render_page "))
    }

    @Test("Only vision_detect_faces offers a face request, and the other tools that touch a head say what they return")
    func faceSwitch() {
        let exempt: Set = [ToolCatalog.detectFacesName, ToolCatalog.listSupportedValuesName]
        for tool in ToolCatalog.all() where !exempt.contains(tool.name) {
            guard case .object(let schema) = tool.inputSchema, case .object(let properties)? = schema["properties"]
            else { continue }
            for (name, definition) in properties {
                guard case .object(let fields) = definition, case .array(let allowed)? = fields["enum"] else { continue }
                #expect(
                    !allowed.compactMap(\.stringValue).contains { $0.lowercased().contains("face") },
                    "\(tool.name).\(name) offers a face request")
            }
        }
        let descriptions = Dictionary(uniqueKeysWithValues: ToolCatalog.all().map { ($0.name, $0.description ?? "") })
        #expect(descriptions[ToolCatalog.detectHumanPoseName]?.contains("not a face detection") == true)
        #expect(descriptions[ToolCatalog.coreMLName]?.contains("faces included") == true)
        #expect(descriptions[ToolCatalog.videoName]?.contains("Face requests are refused") == true)
        #expect(VisionMCPServer.instructions.contains("Faces come only from vision_detect_faces"))
    }
}
