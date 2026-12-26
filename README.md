<p align="center">
  <img src="Resources/icon.png" width="128" height="128" alt="apple-vision-mcp icon: a viewfinder of four corner brackets around a lens">
</p>

# apple-vision-mcp

A local MCP server, written in Swift, that exposes Apple's Vision framework to Claude through its Swift API (`RecognizeTextRequest`, `DetectBarcodesRequest`, `VideoProcessor` and the rest). It ships as a Claude extension, and each of its 23 tools is a permission switch in Claude.

Names, arguments and results follow Vision's own: requests, revisions, `regionOfInterest`, `recognitionLevel`, `CGImagePropertyOrientation` cases and normalized coordinates with the origin at the lower left. Images and videos only: a PDF is refused, and the error names `pdf_render_pages` of [apple-pdf-mcp](https://github.com/eneko-codes/apple-pdf-mcp) for rendering its pages.

Not affiliated with or endorsed by Apple Inc.

## Tools

Row results are paged with `limit` and `offset`. The effect `create` means the tool can create one new PNG file when it is given `outputURL`; the rest only read.

| Tool | Effect | What it does |
|---|---|---|
| `vision_status` | read | Lists the folders this server reaches and the download state of the segmentation model. |
| `vision_list_supported_values` | read | Lists the revisions, languages, symbologies and other values that a Vision request supports. |
| `vision_recognize_text` | read | Recognizes the lines of text in one image file. |
| `vision_recognize_documents` | read | Recognizes the structure of a document in one image file: title, paragraphs, tables, lists and barcodes. |
| `vision_detect_text_rectangles` | read | Locates the text in one image file without reading it. |
| `vision_detect_barcodes` | read | Detects the barcodes and QR codes in one image file and reads their payloads. |
| `vision_classify_image` | read | Classifies the content of one image file into labels with confidences. |
| `vision_detect_faces` | read | Detects the faces in one image file: rectangles, landmarks or capture quality. It identifies nobody. |
| `vision_detect_humans` | read | Detects the people in one image file as bounding boxes. |
| `vision_detect_human_pose` | read | Detects the body, 3D body or hand poses of the people in one image file. |
| `vision_detect_animals` | read | Recognizes the animals in one image file or detects their body poses. |
| `vision_compare_feature_prints` | read | Measures the feature print distance from one image to each of several others; a shorter distance means more similar. |
| `vision_calculate_aesthetics_scores` | read | Scores the aesthetics of one image file. |
| `vision_detect_lens_smudge` | read | Estimates how likely it is that the lens that took one image file was smudged. |
| `vision_generate_saliency` | create | Finds the salient regions of one image file, and creates a PNG heat map there when given outputURL. |
| `vision_detect_contours` | read | Detects the contours in one image file. |
| `vision_detect_rectangles` | create | Detects rectangles or the document in one image file, and creates a PNG of the document mask when given outputURL. |
| `vision_detect_horizon` | read | Detects the angle of the horizon in one image file. |
| `vision_generate_mask` | create | Generates a foreground, person instance or person segmentation mask of one image file, and creates a PNG of it when given outputURL. |
| `vision_segment_object` | create | Segments one object of an image file from a seed, optionally creating a PNG mask and downloading Apple's segmentation model. |
| `vision_align_images` | read | Estimates how one image must move to lie over another, as a translation, a homography or optical flow. |
| `vision_perform_coreml` | create | Runs a compiled Core ML model on one image file, and creates a PNG of the model's image output when given outputURL. |
| `vision_process_video` | read | Runs one Vision request over a video file and reports its observations with their time ranges. |

## What it can reach

The server runs inside the macOS App Sandbox, and the sandbox, not the server's own code, decides which files it can open. It has no setting for folders.

A Finder alias given as an image, a video, a model or a folder is followed to its original, and the result says so. An original that is gone or that the server cannot read fails the call. An alias that already stands at `outputURL` is never followed, so nothing is written through it.

- It can read `~/Desktop`, `~/Documents`, `~/Code` and `~/Downloads`.
- It creates new PNG files (masks and heat maps) only in `~/Downloads`, never over an existing file, never over a file the call reads, and only when a call passes `outputURL`.
- It refuses anything that is not a regular file, apart from the `.mlmodelc` folder of a Core ML model.
- It has no network entitlement. Only `vision_segment_object` with `downloadAssets=true` makes Vision download its segmentation model, through a system service, to the Mac's system storage; no image, file or path is sent.
- It sends no Apple event and opens no app.

The permission macOS asks for is the Files & Folders one, the first time a call reaches `~/Desktop`, `~/Documents` or `~/Downloads`. `~/Code` is not protected by macOS and asks for nothing. If the answer was no, turn the folder on under System Settings → Privacy & Security → Files & Folders → `apple-vision-mcp`; it takes effect at once.

An error says which of two things refused a path. A refusal by macOS (the sandbox or the privacy permission) lists the folders above and says what to do. An ordinary permission error (the file's own mode) says so, and System Settings is not the fix.

`vision_status` names the fixed folders and the path of the program, and reports the state of the segmentation model. It opens no folder, so it never shows a permission dialog. The server shows none at launch either.

## Log

Every call is logged to `~/Library/Logs/codes.eneko.mcp/apple-vision-mcp-<date>.jsonl`, one JSON object a line, readable by your account only and kept for 90 days. A line holds the time, the server and its version, the tool, its effect, the kind of object, the file name and path of each image or video it read or created (names cut to 60 characters), how many there were, the outcome, the kind of error and the duration. It never holds a result, the text of a recognition, or the value of an argument.

## Install

### Requirements

- macOS 27 or later on Apple silicon
- Swift 6.0 or later (Xcode 27 ships it)
- A code signing identity. Ad hoc works, but every rebuild then asks for permission again.

### Build and install

Releases on GitHub carry the source only, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it with the entitlements in `Resources/entitlements.plist`, checks the sandbox and the tools, and writes `dist/apple-vision-mcp.mcpb`. Open that file with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

To keep permissions across rebuilds, sign with a certificate of your own: set `MCPB_SIGN_IDENTITY` to its name or its hash before running the script. An ad-hoc signature has no designated requirement, so macOS ties each permission to the hash of that one binary.

The icon in `Resources/icon.icon` is drawn for this server with Icon Composer, and `Resources/icon.png` is its render.

### Development

```bash
swift build --build-tests
swift test
```

The tests that run Vision itself draw their own text, QR codes, shapes, a page on a table and moving squares, generate a video, and include a photo stored with EXIF orientation 6. They write into a directory under `$TMPDIR` that is removed afterwards. The others run against an in-memory store.

## Known limits

- **Run against the real Vision framework, on drawn images, in the tests:** every tool except the three below, including text, documents, barcodes, classification, rectangles, contours, horizon, saliency, masks, registration and optical flow, and video analysis and tracking on a generated video.
- **Run from Claude with the installed server on macOS 27.3:** text read from invented images in `~/Code` and `~/Downloads`, and a file under `~/Library/Caches` refused by the sandbox with the message above. The first request took 43 seconds and the next ones were fast, so the call limit is 180 seconds. Nothing else was run that way.
- **Not run: the segmentation model.** `vision_segment_object` was never given a downloaded model, so a successful segmentation, the `downloadAssets` path and the scribble seed (whose pixel format Apple does not document; this server passes an 8-bit grayscale buffer) were not run. Its refusals while the model is missing, and the model state in `vision_status`, were.
- **Not run: real detections of faces, people, hands and animals.** No photograph of a real person is used, and Vision finds nothing in a drawing. Those tools were run on drawings in every request variant and return empty results; the conversion of observations to JSON is tested on observations built in code, but landmarks, capture quality, joints, hand chirality and animal labels were never seen on a detection.
- **Not run: a Core ML model.** `vision_perform_coreml` takes a `.mlmodelc` folder. No model was available, so a successful request and an image output were not run; its refusals were.
- **The sandbox was proven on a copy, not on the real folders.** A copy of the binary signed ad hoc under another identifier, with the same entitlements and an invented folder under `~/Library/Caches` in place of `~/Desktop`, read a file inside that folder, and macOS refused a file outside it, a symbolic link inside it that leads out, a path with `..` that leads out, and a new file in a read-only folder. Not run: the real `~/Desktop`, `~/Documents`, `~/Downloads` and `~/Code`, the Files & Folders dialog, and the extension launched by Claude Desktop.
- **A hard link leads out of a folder.** A hard link inside a readable folder to a file elsewhere can be read. The server only creates files, so none can be changed through one.
- **Faces come only from `vision_detect_faces`.** `vision_process_video` refuses every face request, a body pose reports head joints (nose, eyes, ears) and no face, and `vision_perform_coreml` returns whatever its model produces.
- **Registration writes no image.** `vision_align_images` returns transforms and flow at points; which image each transform moves is not verified, so it writes none.
- **Contour points are clipped** to `maxPointsPerContour` in each row, and the result says so. A Core ML feature value is shown as its first 1000 characters, and the rest cannot be read here.
- **One element is never split.** Recognised text comes a line (or a document element) at a time, whole, and every row is reachable with `offset`. A single row longer than 40,000 characters would be cut by the size guard with its notice; none of that size was produced.
- **Video analysis uses each request's default settings**, except the tracking and trajectory arguments.
- **A payload is data, not a command.** The text inside a QR code is whatever its author put there. Nothing here opens a link it holds.
- **The first request after the Mac or the server starts can take about a minute.** The first document request took over 40 seconds, the first optical-flow request about 60, and the first text request from Claude 43; the call limit is 180 seconds. A first text request has failed once with an `e5rt` error from Vision, and the same request succeeded in a new process, so the error tells the caller to try the same call again.

## Licence

MIT.
