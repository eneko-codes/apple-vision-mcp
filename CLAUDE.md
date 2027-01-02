# CLAUDE.md

This server exposes Vision's Swift API: 24 tools over text, document, barcode, classification, face, person, pose, animal, feature-print, aesthetics, lens-smudge, saliency, contour, rectangle, horizon, mask, segmentation, registration, optical-flow, Core ML and video requests.

## Data

Images and videos to run Vision against are drawn or generated under `$TMPDIR`, in a directory made for the test and deleted when it ends. Never a real photo or document, and no photograph of a real person.

## Frameworks

- [Vision](https://developer.apple.com/documentation/vision), the Swift API, for every request: `RecognizeDocumentsRequest` and `DetectLensSmudgeRequest` need macOS 26, `GenerateIterativeSegmentationRequest` macOS 27.
- [Image I/O](https://developer.apple.com/documentation/imageio) for `CGImagePropertyOrientation`, file validation and writing PNGs.
- [Core ML](https://developer.apple.com/documentation/coreml) for `MLModel` and `CoreMLModelContainer`.
- [Data Detection](https://developer.apple.com/documentation/datadetection) for the matches of a document.
- PDFKit is not used: a PDF is refused and the error names `pdf_render_pages` of apple-pdf-mcp.

## Native surface not used

- `OCRTool` and `BarcodeReaderTool` (tools for a `LanguageModelSession`), depth input (`AVDepthData`), `setComputeDevice`, raw feature-print data, optical-flow buffers and 3D joint matrices.
- Every pixel-buffer or sample-buffer input: only files are taken.
- The legacy `VN*` classes.

## Architecture

- `Validation` checks every argument against the tool's own input schema in `ToolCatalog` (type, range, enumeration, unknown members at every depth) and moves a quantity into its range with the standard notice, so a schema and the code that enforces it cannot disagree.
- `ToolCatalog.pathArguments` says which arguments are paths to read, lists of them, or a path to create. `FilePath` is the only code that turns one into the absolute path the store receives, following Finder aliases with `FinderAlias` in every path to read and in the parent folders of a path to create; an alias at the output name is never followed.
- `VisionStore.perform(_:)` takes a validated `VisionCall` and returns a `VisionOutcome` (header fields, rows, and whether the rows are complete). `VisionTools` pages the rows, builds the notices and renders JSON. `SystemVisionStore` is the only code that calls Vision, and `FakeVisionStore` stands in for it in the tests.
- The objects of a call are never set by a tool: the files in `readPaths` and every `outputURL` in the outcome are the objects, so a tool cannot leave one out.
- An argument that is omitted is left at the request's own default, read from a fresh instance. The schema advertises a default only for this server's own `limit`, `offset` and similar.
- The orientation stored in a file is applied when `orientation` is omitted, and images are never reduced.
- Video stops reading once `limit + offset + 1` rows exist or at `analysisBudget`, and marks the result partial.
- `vision_detect_faces` is the only tool whose request can be a face request: no other `request` enumeration holds one (`CatalogueTests` checks it), and `vision_process_video` refuses any request whose name contains "face" before it validates anything.
- Anything that is not a `ToolError` becomes `ToolError.visionRequestFailed`, whose text tells the caller to try the same call again: a first request has failed with an `e5rt` error that its repetition did not.
- The folders are the person's choice: `ChosenFolders` opens the panel, keeps the bookmarks and reopens them, and no code or entitlement names one.
- A file is opened with `open(2)` and its error number is what decides the message: `EPERM` is the sandbox or a privacy refusal, `EACCES` the file's own permissions. An output is created with `O_EXCL`, so it can never replace a file, and is refused beforehand when it is, or is another name of, a file the call reads.
