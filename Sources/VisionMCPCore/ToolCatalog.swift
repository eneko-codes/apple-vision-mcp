import Foundation

public enum ToolCatalog {

    public static let statusName = "vision_status"
    public static let listSupportedValuesName = "vision_list_supported_values"
    public static let recognizeTextName = "vision_recognize_text"
    public static let recognizeDocumentsName = "vision_recognize_documents"
    public static let detectTextRectanglesName = "vision_detect_text_rectangles"
    public static let detectBarcodesName = "vision_detect_barcodes"
    public static let classifyImageName = "vision_classify_image"
    public static let detectFacesName = "vision_detect_faces"
    public static let detectHumansName = "vision_detect_humans"
    public static let detectHumanPoseName = "vision_detect_human_pose"
    public static let detectAnimalsName = "vision_detect_animals"
    public static let featurePrintDistanceName = "vision_compare_feature_prints"
    public static let aestheticsName = "vision_calculate_aesthetics_scores"
    public static let lensSmudgeName = "vision_detect_lens_smudge"
    public static let saliencyName = "vision_generate_saliency"
    public static let contoursName = "vision_detect_contours"
    public static let rectanglesName = "vision_detect_rectangles"
    public static let horizonName = "vision_detect_horizon"
    public static let maskName = "vision_generate_mask"
    public static let segmentObjectName = "vision_segment_object"
    public static let registerImagesName = "vision_align_images"
    public static let coreMLName = "vision_perform_coreml"
    public static let videoName = "vision_process_video"

    public static let timeout = Duration.seconds(180)
    public static let analysisBudget = Duration.seconds(150)

    public static let limitRange = 1...100
    public static let offsetRange = 0...10_000_000
    public static let defaultLimit = 25
    public static let defaultLimits: [String: Int] = [
        recognizeDocumentsName: 15, contoursName: 10, listSupportedValuesName: 100,
        classifyImageName: 50, detectFacesName: 10, detectHumanPoseName: 10, detectAnimalsName: 10,
        videoName: 15,
    ]
    public static let pointsPerContourRange = 1...1000
    public static let defaultPointsPerContour = 50
    public static let segmentationPointsWithPoint = 13
    public static let segmentationPointsWithBox = 11
    public static let minimumTrajectoryLength = 5
    public static let handCountRange = 1...6
    public static let unitRange = 0.0...1.0
    public static let featureDescriptionWidth = 1_000
    public static let urlsRange = 1...50
    public static let maximumImageDimensionRange = 1...16_384

    public static func limit(for tool: String) -> Int { defaultLimits[tool] ?? defaultLimit }

    public enum PathKind: Sendable {
        case read
        case readList
        case write
    }

    public static let pathArguments: [String: [String: PathKind]] = [
        recognizeTextName: ["url": .read], recognizeDocumentsName: ["url": .read],
        detectTextRectanglesName: ["url": .read], detectBarcodesName: ["url": .read],
        classifyImageName: ["url": .read], detectFacesName: ["url": .read],
        detectHumansName: ["url": .read], detectHumanPoseName: ["url": .read],
        detectAnimalsName: ["url": .read],
        featurePrintDistanceName: ["url": .read, "urls": .readList],
        aestheticsName: ["url": .read], lensSmudgeName: ["url": .read],
        saliencyName: ["url": .read, "outputURL": .write], contoursName: ["url": .read],
        rectanglesName: ["url": .read, "outputURL": .write], horizonName: ["url": .read],
        maskName: ["url": .read, "outputURL": .write],
        segmentObjectName: ["url": .read, "seedScribbleBuffer": .read, "outputURL": .write],
        registerImagesName: ["sourceURL": .read, "targetURL": .read],
        coreMLName: ["url": .read, "model": .read, "outputURL": .write],
        videoName: ["url": .read],
    ]

    public static func all() -> [Tool] {
        [
            ChosenFolders.tool(prefix: "vision"),
            status, listSupportedValues, recognizeText, recognizeDocuments, detectTextRectangles,
            detectBarcodes, classifyImage, detectFaces, detectHumans, detectHumanPose, detectAnimals,
            featurePrintDistance, aesthetics, lensSmudge, saliency, detectContours, detectRectangles,
            horizon, mask, segmentObject, registerImages, coreML, video,
        ]
    }

    private static func object(
        _ properties: [String: Value], required: [String] = [], description: String? = nil
    ) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"), "properties": .object(properties),
            "additionalProperties": .bool(false),
        ]
        if !required.isEmpty { schema["required"] = .array(required.map { .string($0) }) }
        if let description { schema["description"] = .string(description) }
        return .object(schema)
    }

    private static func string(_ description: String, allowed: [String]? = nil) -> Value {
        var schema: [String: Value] = ["type": .string("string"), "description": .string(description)]
        if let allowed { schema["enum"] = .array(allowed.map { .string($0) }) }
        return .object(schema)
    }

    private static func integer(_ description: String, range: ClosedRange<Int>, default fallback: Int? = nil)
        -> Value
    {
        var schema: [String: Value] = [
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
        ]
        if let fallback { schema["default"] = .int(fallback) }
        return .object(schema)
    }

    private static func number(_ description: String, range: ClosedRange<Double>) -> Value {
        .object([
            "type": .string("number"), "description": .string(description),
            "minimum": .double(range.lowerBound), "maximum": .double(range.upperBound),
        ])
    }

    private static func boolean(_ description: String) -> Value {
        .object(["type": .string("boolean"), "description": .string(description)])
    }

    private static func array(_ description: String, of items: Value, count: ClosedRange<Int>? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("array"), "description": .string(description), "items": items,
        ]
        if let count {
            schema["minItems"] = .int(count.lowerBound)
            schema["maxItems"] = .int(count.upperBound)
        }
        return .object(schema)
    }

    private static func fraction(_ description: String) -> Value { number(description, range: unitRange) }

    private static func pointSchema(_ description: String) -> Value {
        object(
            [
                "x": fraction("Horizontal position as a fraction of the image width, 0 at the left edge."),
                "y": fraction("Vertical position as a fraction of the image height, 0 at the bottom edge."),
            ], required: ["x", "y"], description: description)
    }

    private static func rectSchema(_ description: String) -> Value {
        object(
            [
                "x": fraction("Left edge as a fraction of the image width, 0 at the left edge."),
                "y": fraction("Bottom edge as a fraction of the image height, 0 at the bottom edge."),
                "width": fraction("Width as a fraction of the image width."),
                "height": fraction("Height as a fraction of the image height."),
            ], required: ["x", "y", "width", "height"], description: description)
    }

    private static let cornersSchema: Value = {
        let corner = pointSchema("A corner, normalized to the image, origin at the lower left.")
        return object(
            ["topLeft": corner, "topRight": corner, "bottomRight": corner, "bottomLeft": corner],
            required: ["topLeft", "topRight", "bottomRight", "bottomLeft"],
            description: "The four corners of a quadrilateral, each a point normalized to the image, origin at the lower left.")
    }()

    private static let orientationNames = [
        "up", "upMirrored", "down", "downMirrored", "leftMirrored", "right", "rightMirrored", "left",
    ]

    private static func readPath(_ role: String) -> String {
        "\(role) Absolute, ~/ or file:// path."
    }

    private static func newPath(_ role: String) -> String {
        "\(role) A new file, as a path or file:// URL."
    }

    private static func imageProperties(_ extra: [String: Value] = [:]) -> [String: Value] {
        var properties: [String: Value] = [
            "url": string(readPath("Image file to analyse.")),
            "orientation": string(
                "How the stored pixels are rotated or mirrored; omitted, the orientation stored in the file applies.",
                allowed: orientationNames),
            "regionOfInterest": rectSchema(
                "Part of the image to analyse, normalized to the image, origin at the lower left; omitted, all of it."),
            "revision": string("Revision case name such as revision3; omitted, the request's latest."),
        ]
        for (name, schema) in extra { properties[name] = schema }
        return properties
    }

    private static func paging(_ tool: String, _ things: String) -> [String: Value] {
        [
            "limit": integer("Number of \(things) to list.", range: limitRange, default: limit(for: tool)),
            "offset": integer("Number of \(things) to skip.", range: offsetRange, default: 0),
        ]
    }

    private static let cropAndScale = string(
        "How Vision fits the image to the model's input; omitted, the request's own choice.",
        allowed: ["centerCrop", "scaleToFit", "scaleToFill", "scaleToFitPlus90CCWRotation", "scaleToFillPlus90CCWRotation"])

    private static let includeCorners = boolean(
        "Also report the four corner points of each quadrilateral, left out otherwise.")

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    private static let createsFile = Tool.Annotations(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false)
    private static let createsFileOrDownloads = Tool.Annotations(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true)

    private static func tool(
        _ name: String, _ title: String, on objectKind: String, does: String,
        properties: [String: Value], required: [String] = [],
        creates: Bool = false, downloads: String? = nil
    ) -> Tool {
        Tool(
            name: name, title: title, description: does,
            inputSchema: object(properties, required: required),
            annotations: downloads != nil ? createsFileOrDownloads : creates ? createsFile : readOnly,
            effect: creates ? .create : .read, on: objectKind, unconfirmedBecause: downloads)
    }

    static let status = tool(
        statusName, "Vision folders and assets", on: "status",
        does: "Shows the folders the person chose for this server and the download state of the segmentation model.",
        properties: [:])

    static let listSupportedValues = tool(
        listSupportedValuesName, "List what a Vision request supports", on: "request",
        does: "Lists the revisions, languages, symbologies and other values that a Vision request supports.",
        properties: [
            "request": string(
                "Request to ask, named like its Swift type without Request and with a lowercase first letter.",
                allowed: SupportedValues.requestNames),
            "recognitionLevel": string(
                "For recognizeText: the level whose languages are listed; omitted, accurate.", allowed: ["accurate", "fast"]),
        ].merging(paging(listSupportedValuesName, "rows")) { $1 },
        required: ["request"])

    static let recognizeText = tool(
        recognizeTextName, "Recognize text in an image", on: "image",
        does: "Recognizes the lines of text in one image file.",
        properties: imageProperties(
            [
                "includeCorners": includeCorners,
                "recognitionLevel": string("Accuracy against speed; omitted, Vision decides.", allowed: ["accurate", "fast"]),
                "recognitionLanguages": array(
                    "BCP-47 identifiers in order of preference; omitted, Vision decides.", of: string("A BCP-47 language identifier.")),
                "automaticallyDetectsLanguage": boolean("Let Vision detect the language; omitted, Vision decides."),
                "usesLanguageCorrection": boolean("Apply language correction; omitted, Vision decides."),
                "customWords": array("Words to add to the vocabulary used by language correction.", of: string("A word.")),
                "minimumTextHeightFraction": number(
                    "Smallest text height to recognize, as a fraction of the image height.", range: unitRange),
                "maxCandidateCount": integer(
                    "Candidates to ask for on each line.", range: 1...10, default: 1),
            ].merging(paging(recognizeTextName, "lines")) { $1 }),
        required: ["url"])

    static let recognizeDocuments = tool(
        recognizeDocumentsName, "Recognize a document's structure", on: "image",
        does: "Recognizes the structure of a document in one image file: title, paragraphs, tables, lists and barcodes.",
        properties: imageProperties(
            [
                "includeCorners": includeCorners,
                "textRecognitionOptions": object(
                    [
                        "minimumTextHeightFraction": number("Smallest text height, as a fraction of the image height.", range: unitRange),
                        "automaticallyDetectLanguage": boolean("Let Vision detect the language."),
                        "recognitionLanguages": array("BCP-47 identifiers in order of preference.", of: string("A BCP-47 language identifier.")),
                        "useLanguageCorrection": boolean("Apply language correction."),
                        "customWords": array("Words to add to the vocabulary.", of: string("A word.")),
                        "maximumCandidateCount": integer("Candidates kept for each line.", range: 1...10),
                    ], description: "Text recognition settings; omitted members are left to Vision."),
                "barcodeDetectionOptions": object(
                    [
                        "enabled": boolean("Detect barcodes in the document."),
                        "symbologies": array(
                            "BarcodeSymbology case names to look for.", of: string("A symbology.", allowed: SupportedValues.symbologyNames)),
                        "coalesceCompositeSymbologies": boolean("Merge composite symbologies into one observation."),
                    ], description: "Barcode detection settings; omitted members are left to Vision."),
            ].merging(paging(recognizeDocumentsName, "elements")) { $1 }),
        required: ["url"])

    static let detectTextRectangles = tool(
        detectTextRectanglesName, "Detect where text is", on: "image",
        does: "Locates the text in one image file without reading it.",
        properties: imageProperties(
            ["includeCorners": includeCorners, "reportCharacterBoxes": boolean("Also report the corners of each character.")]
                .merging(paging(detectTextRectanglesName, "boxes")) { $1 }),
        required: ["url"])

    static let detectBarcodes = tool(
        detectBarcodesName, "Detect barcodes and QR codes", on: "image",
        does: "Detects the barcodes and QR codes in one image file and reads their payloads.",
        properties: imageProperties(
            [
                "includeCorners": includeCorners,
                "symbologies": array(
                    "BarcodeSymbology case names to look for; omitted, all of them.",
                    of: string("A symbology.", allowed: SupportedValues.symbologyNames)),
                "coalescesCompositeSymbologies": boolean("Merge composite symbologies into one observation; omitted, Vision decides."),
            ].merging(paging(detectBarcodesName, "codes")) { $1 }),
        required: ["url"])

    static let classifyImage = tool(
        classifyImageName, "Classify an image", on: "image",
        does: "Classifies the content of one image file into labels with confidences.",
        properties: imageProperties(
            [
                "cropAndScaleAction": cropAndScale,
                "minimumPrecision": number("Keep classifications with this precision; goes with forRecall.", range: unitRange),
                "forRecall": number("The recall at which minimumPrecision is tested.", range: unitRange),
                "minimumRecall": number("Keep classifications with this recall; goes with forPrecision.", range: unitRange),
                "forPrecision": number("The precision at which minimumRecall is tested.", range: unitRange),
            ].merging(paging(classifyImageName, "classifications")) { $1 }),
        required: ["url"])

    static let detectFaces = tool(
        detectFacesName, "Detect faces", on: "image",
        does: "Detects the faces in one image file: rectangles, landmarks or capture quality. It identifies nobody.",
        properties: imageProperties(
            [
                "request": string(
                    "Which request to run; omitted, faceRectangles.",
                    allowed: ["faceRectangles", "faceLandmarks", "faceCaptureQuality"])
            ].merging(paging(detectFacesName, "faces")) { $1 }),
        required: ["url"])

    static let detectHumans = tool(
        detectHumansName, "Detect people", on: "image",
        does: "Detects the people in one image file as bounding boxes.",
        properties: imageProperties(
            ["upperBodyOnly": boolean("Detect upper bodies only; omitted, Vision decides.")]
                .merging(paging(detectHumansName, "people")) { $1 }),
        required: ["url"])

    static let detectHumanPose = tool(
        detectHumanPoseName, "Detect human pose", on: "image",
        does: "Detects the body, 3D body or hand poses of the people in one image file.",
        properties: imageProperties(
            [
                "request": string(
                    "Which request to run; omitted, bodyPose.", allowed: ["bodyPose", "bodyPose3D", "handPose"]),
                "detectsHands": boolean("For bodyPose: also detect hands; omitted, Vision decides."),
                "maximumHandCount": integer("For handPose: number of hands to detect.", range: handCountRange),
            ].merging(paging(detectHumanPoseName, "people")) { $1 }),
        required: ["url"])

    static let detectAnimals = tool(
        detectAnimalsName, "Detect animals", on: "image",
        does: "Recognizes the animals in one image file or detects their body poses.",
        properties: imageProperties(
            [
                "request": string(
                    "Which request to run; omitted, recognizeAnimals.", allowed: ["recognizeAnimals", "bodyPose"])
            ].merging(paging(detectAnimalsName, "animals")) { $1 }),
        required: ["url"])

    static let featurePrintDistance = tool(
        featurePrintDistanceName, "Compare images by feature print", on: "image",
        does: "Measures the feature print distance from one image to each of several others; a shorter distance means more similar.",
        properties: imageProperties(
            [
                "urls": array(
                    readPath("Images to compare with url."),
                    of: string("An image path, absolute, starting with ~, or a file:// URL."), count: urlsRange),
                "cropAndScaleAction": cropAndScale,
            ].merging(paging(featurePrintDistanceName, "distances")) { $1 }).merging(
                ["orientation": string("Orientation applied to every image; omitted, each file's own.", allowed: orientationNames)]
            ) { $1 },
        required: ["url", "urls"])

    static let aesthetics = tool(
        aestheticsName, "Calculate aesthetics scores", on: "image",
        does: "Scores the aesthetics of one image file.",
        properties: imageProperties(["cropAndScaleAction": cropAndScale]),
        required: ["url"])

    static let lensSmudge = tool(
        lensSmudgeName, "Detect lens smudge", on: "image",
        does: "Estimates how likely it is that the lens that took one image file was smudged.",
        properties: imageProperties(["cropAndScaleAction": cropAndScale]),
        required: ["url"])

    static let saliency = tool(
        saliencyName, "Generate a saliency map", on: "image",
        does: "Finds the salient regions of one image file, and creates a PNG heat map there when given outputURL.",
        properties: imageProperties(
            [
                "includeCorners": includeCorners,
                "request": string(
                    "Which request to run; omitted, attention.", allowed: ["attention", "objectness"]),
                "outputURL": string(newPath("Heat map PNG to create; omitted, none.")),
            ].merging(paging(saliencyName, "salient objects")) { $1 }),
        required: ["url"], creates: true)

    static let detectContours = tool(
        contoursName, "Detect contours", on: "image",
        does: "Detects the contours in one image file.",
        properties: imageProperties(
            [
                "contrastAdjustment": number("Contrast adjustment; omitted, Vision decides.", range: 0.0...3.0),
                "contrastPivot": number("Pivot of the contrast adjustment; omitted, Vision decides.", range: unitRange),
                "detectsDarkOnLight": boolean("Look for dark shapes on a light background; omitted, Vision decides."),
                "maximumImageDimension": integer(
                    "Longest side, in pixels, Vision scales the image to before detecting.", range: maximumImageDimensionRange),
                "polygonApproximationEpsilon": number(
                    "Simplify each contour with this epsilon before reporting it.", range: 0.0...1.0),
                "maxPointsPerContour": integer(
                    "Points reported for one contour.", range: pointsPerContourRange,
                    default: defaultPointsPerContour),
            ].merging(paging(contoursName, "contours")) { $1 }),
        required: ["url"])

    static let detectRectangles = tool(
        rectanglesName, "Detect rectangles and documents", on: "image",
        does: "Detects rectangles or the document in one image file, and creates a PNG of the document mask when given outputURL.",
        properties: imageProperties(
            [
                "includeCorners": includeCorners,
                "request": string("Which request to run; omitted, rectangles.", allowed: ["rectangles", "documentSegmentation"]),
                "minimumAspectRatio": number("For rectangles: smallest aspect ratio.", range: unitRange),
                "maximumAspectRatio": number("For rectangles: largest aspect ratio.", range: unitRange),
                "quadratureToleranceDegrees": number("For rectangles: tolerance of right angles, in degrees.", range: 0.0...45.0),
                "minimumSize": number("For rectangles: smallest side, as a fraction of the shorter image side.", range: unitRange),
                "minimumConfidence": number("For rectangles: smallest confidence kept.", range: unitRange),
                "maximumObservations": integer(
                    "For rectangles: rectangles to report, 0 for all; omitted, Vision decides.", range: 0...1_000),
                "outputURL": string(newPath("For documentSegmentation: mask PNG to create; omitted, none.")),
            ].merging(paging(rectanglesName, "rectangles")) { $1 }),
        required: ["url"], creates: true)

    static let horizon = tool(
        horizonName, "Detect the horizon", on: "image",
        does: "Detects the angle of the horizon in one image file.",
        properties: imageProperties(),
        required: ["url"])

    static let mask = tool(
        maskName, "Generate a mask", on: "image",
        does: "Generates a foreground, person instance or person segmentation mask of one image file, and creates a PNG of it when given outputURL.",
        properties: imageProperties(
            [
                "request": string(
                    "Which request to run; omitted, foregroundInstanceMask.",
                    allowed: ["foregroundInstanceMask", "personInstanceMask", "personSegmentation"]),
                "instances": array(
                    "Instance indexes to render; omitted, all of them.",
                    of: .object(["type": .string("integer"), "description": .string("An instance index.")])),
                "output": string(
                    "For instance requests: what outputURL receives; omitted, scaledMask.",
                    allowed: ["mask", "scaledMask", "maskedImage"]),
                "croppedToInstancesExtent": boolean("For maskedImage: crop to the extent of the instances."),
                "qualityLevel": string("For personSegmentation: the quality level; omitted, Vision decides.", allowed: ["accurate", "balanced", "fast"]),
                "outputURL": string(newPath("PNG to create; omitted, none.")),
            ]),
        required: ["url"], creates: true)

    static let segmentObject = tool(
        segmentObjectName, "Segment an object from a seed", on: "image",
        does: "Segments one object of an image file from a seed, optionally creating a PNG mask and downloading Apple's segmentation model.",
        properties: imageProperties(
            [
                "seedPoint": pointSchema("Seed point inside the object; give exactly one seed."),
                "seedBox": rectSchema("Seed box around the object; give exactly one seed."),
                "seedScribbleBuffer": string(readPath("Grayscale image of scribbles as large as url, used as the seed; give exactly one seed.")),
                "includedPoints": array("Points inside the object.", of: pointSchema("A point inside the object."), count: 0...segmentationPointsWithPoint),
                "excludedPoints": array("Points outside the object.", of: pointSchema("A point outside the object."), count: 0...segmentationPointsWithPoint),
                "qualityLevel": string("Quality level; omitted, balanced.", allowed: ["accurate", "balanced", "fast"]),
                "downloadAssets": boolean("Download the segmentation model from Apple when it is missing."),
                "outputURL": string(newPath("Mask PNG to create; omitted, none.")),
            ]),
        required: ["url"], creates: true,
        downloads: "Only downloadAssets=true uses the network, to fetch Apple's segmentation model; no image, file or path of the user is sent.")

    static let registerImages = tool(
        registerImagesName, "Register two images", on: "image",
        does: "Estimates how one image must move to lie over another, as a translation, a homography or optical flow.",
        properties: [
            "sourceURL": string(readPath("The source image.")),
            "targetURL": string(readPath("The target image.")),
            "orientation": string("Orientation applied to both images; omitted, each file's own.", allowed: orientationNames),
            "request": string(
                "Which request to run; omitted, translational.",
                allowed: ["translational", "homographic", "opticalFlow"]),
            "computationAccuracy": string(
                "For opticalFlow: the accuracy; omitted, Vision decides.", allowed: ["low", "medium", "high", "veryHigh"]),
            "points": array(
                "For opticalFlow: points at which to read the flow; omitted, the centre.",
                of: pointSchema("A point at which to read the flow."), count: 1...100),
        ].merging(paging(registerImagesName, "points")) { $1 },
        required: ["sourceURL", "targetURL"])

    static let coreML = tool(
        coreMLName, "Run a Core ML model through Vision", on: "image",
        does: "Runs a compiled Core ML model on one image file, and creates a PNG of the model's image output when given outputURL.",
        properties: imageProperties(
            [
                "model": string(readPath("The compiled model: a folder whose name ends in .mlmodelc.")),
                "cropAndScaleAction": cropAndScale,
                "outputURL": string(newPath("PNG of an image output to create; omitted, none.")),
            ].merging(paging(coreMLName, "observations")) { $1 }),
        required: ["url", "model"], creates: true)

    static let videoRequests = [
        "recognizeText", "detectBarcodes", "detectTextRectangles", "classifyImage", "detectRectangles",
        "detectHorizon", "detectContours", "detectHumanRectangles", "detectHumanBodyPose",
        "detectHumanHandPose", "recognizeAnimals", "calculateImageAestheticsScores",
        "generateAttentionBasedSaliencyImage", "generateObjectnessBasedSaliencyImage", "trackObject",
        "trackRectangle", "detectTrajectories",
    ]

    static let video = tool(
        videoName, "Analyse a video", on: "video",
        does: "Runs one Vision request over a video file and reports its observations with their time ranges.",
        properties: [
            "url": string(readPath("Video file to analyse.")),
            "includeCorners": includeCorners,
            "request": string("Which request to run.", allowed: videoRequests),
            "cadence": object(
                [
                    "timeInterval": number("Analyse one frame every this many seconds.", range: 0.001...3600.0),
                    "frameInterval": integer("Analyse one frame in this many.", range: 1...100_000),
                ], description: "How often to analyse a frame, by timeInterval or frameInterval; omitted, the request's own."),
            "timeRange": object(
                [
                    "start": number("Start, in seconds from the beginning of the video.", range: 0.0...1_000_000.0),
                    "duration": number("Duration, in seconds.", range: 0.001...1_000_000.0),
                ], required: ["start", "duration"], description: "The part of the video to analyse; omitted, all of it."),
            "boundingBox": rectSchema("For trackObject: the object's initial box in the first analysed frame."),
            "corners": cornersSchema,
            "trackingLevel": string("For trackRectangle: the tracking level.", allowed: ["accurate", "fast"]),
            "trajectoryLength": integer(
                "For detectTrajectories: the number of points of a trajectory.",
                range: minimumTrajectoryLength...1_000, default: minimumTrajectoryLength),
            "objectMinimumNormalizedRadius": number("For detectTrajectories: smallest object radius, as a fraction of the frame.", range: unitRange),
            "objectMaximumNormalizedRadius": number("For detectTrajectories: largest object radius, as a fraction of the frame.", range: unitRange),
        ].merging(paging(videoName, "results")) { $1 },
        required: ["url", "request"])
}
