import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit

// MARK: - Editor tools

enum EditorTool: String, CaseIterable, Identifiable {
    case adjust, looks, retouch, crop, stamp
    var id: String { rawValue }

    var title: String {
        switch self {
        case .adjust: return "ADJUST"
        case .looks: return "LOOKS"
        case .retouch: return "RETOUCH"
        case .crop: return "CROP"
        case .stamp: return "STAMP"
        }
    }

    var icon: String {
        switch self {
        case .adjust: return "slider.horizontal.3"
        case .looks: return "camera.aperture"
        case .retouch: return "paintbrush.pointed"
        case .crop: return "crop.rotate"
        case .stamp: return "calendar.badge.clock"
        }
    }
}

// MARK: - Retouch strokes

enum RetouchTool: String, CaseIterable, Identifiable {
    case smooth, detail, brighten
    var id: String { rawValue }

    var title: String {
        switch self {
        case .smooth: return "SMOOTH"
        case .detail: return "DETAIL"
        case .brighten: return "BRIGHTEN"
        }
    }

    var icon: String {
        switch self {
        case .smooth: return "wind"
        case .detail: return "sparkles"
        case .brighten: return "sun.max"
        }
    }
}

/// One painted brush gesture. Points are normalized (0...1) with a top-left
/// origin, measured in the *post-geometry* image space so masks line up with
/// the cropped/rotated photo. Brush size is a radius relative to the image's
/// short edge.
struct RetouchStroke: Equatable, Hashable {
    var tool: RetouchTool
    var isEraser: Bool
    var brushSize: Double
    var points: [CGPoint]

    func hash(into hasher: inout Hasher) {
        hasher.combine(tool)
        hasher.combine(isEraser)
        hasher.combine(brushSize)
        hasher.combine(points.count)
        for p in points {
            hasher.combine(p.x)
            hasher.combine(p.y)
        }
    }
}

// MARK: - Geometry

struct GeometryEdit: Equatable, Hashable {
    /// Clockwise 90-degree turns, always normalized to 0...3.
    var quarterTurns: Int = 0
    var flippedHorizontally: Bool = false
    /// Normalized crop in the displayed (rotated + flipped) image, top-left origin.
    var cropRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)

    static let fullCrop = CGRect(x: 0, y: 0, width: 1, height: 1)
    var isIdentity: Bool { quarterTurns == 0 && !flippedHorizontally && cropRect == Self.fullCrop }

    func hash(into hasher: inout Hasher) {
        hasher.combine(quarterTurns)
        hasher.combine(flippedHorizontally)
        hasher.combine(cropRect.origin.x)
        hasher.combine(cropRect.origin.y)
        hasher.combine(cropRect.width)
        hasher.combine(cropRect.height)
    }
}

// MARK: - Recipe

/// Full non-destructive edit state. Pipeline order:
/// geometry -> look -> adjustments -> retouch -> date stamp / frame.
struct EditRecipe: Equatable {
    var geometry = GeometryEdit()
    var lookCameraID: String?
    var lookStrength: Double = 0.85
    var adjustments = EditAdjustments.neutral
    var retouchStrokes: [RetouchStroke] = []
    var dateStampOn = false
    var frame: FrameStyle = .none
}

// MARK: - View model

final class EditorViewModel: ObservableObject {
    // Published UI state (main thread only).
    @Published private(set) var recipe = EditRecipe()
    @Published var activeTool: EditorTool = .adjust {
        didSet {
            // Retouch previews omit the stamp/frame so painted coordinates
            // always map onto the un-framed image extent.
            if oldValue == .retouch || activeTool == .retouch { scheduleRender() }
        }
    }
    @Published private(set) var previewImage: UIImage?
    @Published private(set) var basePreview: UIImage?      // pre-recipe working copy (before/after)
    @Published var isComparing = false
    @Published private(set) var isSaving = false
    @Published var saveFailed = false
    @Published private(set) var isReady = false
    @Published private(set) var loadFailed = false
    @Published private(set) var lookThumbnails: [String: UIImage] = [:]
    @Published private(set) var noneLookThumbnail: UIImage?

    // Retouch tool state
    @Published var activeRetouchTool: RetouchTool = .smooth
    @Published var brushSize: Double = 0.06   // radius, fraction of short edge
    @Published var eraserOn = false

    @Published private(set) var undoStack: [EditRecipe] = []
    @Published private(set) var redoStack: [EditRecipe] = []
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    let stampDate = Date()

    private static let undoLimit = 25
    private static let previewLongEdge: CGFloat = 1600

    private let renderQueue = DispatchQueue(label: "com.nicksepka.sedatedlens.editor.render", qos: .userInitiated)
    private let pipeline = EditorPipeline()

    // Queue-confined after setup completes; read-only afterwards.
    private var workingBase: CIImage?
    private var fullResBase: CIImage?

    private var renderGeneration = 0
    private var renderInFlight = false
    private var transactionBase: EditRecipe?
    private var liveStroke: RetouchStroke?
    private var thumbnailsRequested = false

    init(original: UIImage) {
        setUp(with: original)
    }

    private func setUp(with original: UIImage) {
        renderQueue.async { [weak self] in
            guard let self else { return }
            guard let oriented = EditorPipeline.orientedCIImage(from: original),
                  oriented.extent.width >= 2, oriented.extent.height >= 2 else {
                DispatchQueue.main.async { [weak self] in self?.loadFailed = true }
                return
            }
            self.fullResBase = oriented
            let scaled = EditorPipeline.downscaled(oriented, longEdge: Self.previewLongEdge)
            // Rasterize once so slider re-renders never re-decode the original.
            let working = EditorPipeline.rasterized(scaled) ?? scaled
            self.workingBase = working
            let baseUI = FilterEngine.shared.uiImage(from: working)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.basePreview = baseUI
                self.isReady = true
                self.scheduleRender()
            }
        }
    }

    // MARK: Recipe mutation + undo

    /// Call before a continuous gesture (slider drag, brush stroke) begins.
    func beginTransaction() {
        guard transactionBase == nil else { return }
        transactionBase = recipe
    }

    func endTransaction() {
        guard let base = transactionBase else { return }
        transactionBase = nil
        if base != recipe { pushUndo(base) }
    }

    private func pushUndo(_ snapshot: EditRecipe) {
        undoStack.append(snapshot)
        if undoStack.count > Self.undoLimit { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    /// Discrete change: records undo unless a transaction is already open.
    func setRecipe(_ new: EditRecipe) {
        guard new != recipe else { return }
        if transactionBase == nil { pushUndo(recipe) }
        recipe = new
        scheduleRender()
    }

    /// Continuous change inside an open transaction (no per-tick undo entries).
    private func setRecipeLive(_ new: EditRecipe) {
        guard new != recipe else { return }
        if transactionBase == nil {
            // Fallback if a control mutates without begin/end bracketing.
            pushUndo(recipe)
        }
        recipe = new
        scheduleRender()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(recipe)
        recipe = previous
        scheduleRender()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(recipe)
        recipe = next
        scheduleRender()
    }

    // MARK: Adjustments

    func adjustmentBinding(_ keyPath: WritableKeyPath<EditAdjustments, Double>) -> Binding<Double> {
        Binding(
            get: { [weak self] in self?.recipe.adjustments[keyPath: keyPath] ?? 0 },
            set: { [weak self] value in
                guard let self else { return }
                var new = self.recipe
                new.adjustments[keyPath: keyPath] = value
                self.setRecipeLive(new)
            }
        )
    }

    func resetAdjustment(_ keyPath: WritableKeyPath<EditAdjustments, Double>) {
        var new = recipe
        new.adjustments[keyPath: keyPath] = 0
        setRecipe(new)
    }

    func resetAllAdjustments() {
        var new = recipe
        new.adjustments = .neutral
        setRecipe(new)
    }

    // MARK: Looks

    func selectLook(_ cameraID: String?) {
        var new = recipe
        new.lookCameraID = cameraID
        if cameraID != nil, new.lookStrength <= 0.001 { new.lookStrength = 0.85 }
        setRecipe(new)
    }

    var lookStrengthBinding: Binding<Double> {
        Binding(
            get: { [weak self] in self?.recipe.lookStrength ?? 0 },
            set: { [weak self] value in
                guard let self else { return }
                var new = self.recipe
                new.lookStrength = value
                self.setRecipeLive(new)
            }
        )
    }

    func prepareLookThumbnails() {
        guard !thumbnailsRequested, isReady else { return }
        thumbnailsRequested = true
        renderQueue.async { [weak self] in
            guard let self, let base = self.workingBase else { return }
            let small = EditorPipeline.rasterized(EditorPipeline.downscaled(base, longEdge: 220))
            guard let small else { return }
            if let none = FilterEngine.shared.uiImage(from: small) {
                DispatchQueue.main.async { [weak self] in self?.noneLookThumbnail = none }
            }
            // One block per camera so preview renders can interleave on the queue.
            for camera in RetroCameraModel.all {
                self.renderQueue.async { [weak self] in
                    guard let self else { return }
                    var neutral = camera
                    neutral.frame = .none
                    neutral.dateStampDefault = false
                    let out = FilterEngine.shared.render(small, camera: neutral, timestamp: nil)
                    guard let ui = FilterEngine.shared.uiImage(from: out) else { return }
                    DispatchQueue.main.async { [weak self] in
                        self?.lookThumbnails[camera.id] = ui
                    }
                }
            }
        }
    }

    // MARK: Retouch

    func beginRetouchStroke(at normalizedPoint: CGPoint) {
        guard isReady else { return }
        beginTransaction()
        liveStroke = RetouchStroke(
            tool: activeRetouchTool,
            isEraser: eraserOn,
            brushSize: brushSize,
            points: [normalizedPoint]
        )
        scheduleRender()
    }

    func continueRetouchStroke(to normalizedPoint: CGPoint) {
        guard var stroke = liveStroke else { return }
        if let last = stroke.points.last {
            let dx = last.x - normalizedPoint.x, dy = last.y - normalizedPoint.y
            // Skip sub-pixel jitter; keeps stroke arrays and mask redraws small.
            if (dx * dx + dy * dy).squareRoot() < 0.003 { return }
        }
        if stroke.points.count < 4000 { stroke.points.append(normalizedPoint) }
        liveStroke = stroke
        scheduleRender()
    }

    func endRetouchStroke() {
        guard let stroke = liveStroke else { return }
        liveStroke = nil
        var new = recipe
        new.retouchStrokes.append(stroke)
        setRecipeLive(new)
        endTransaction()
    }

    func clearStrokes(for tool: RetouchTool) {
        var new = recipe
        new.retouchStrokes.removeAll { $0.tool == tool }
        setRecipe(new)
    }

    func strokeCount(for tool: RetouchTool) -> Int {
        recipe.retouchStrokes.filter { $0.tool == tool }.count
    }

    // MARK: Crop / geometry

    func applyGeometry(_ geometry: GeometryEdit) {
        var new = recipe
        var g = geometry
        g.quarterTurns = ((g.quarterTurns % 4) + 4) % 4
        g.cropRect = g.cropRect.standardized.intersection(GeometryEdit.fullCrop)
        if g.cropRect.isNull || g.cropRect.width < 0.02 || g.cropRect.height < 0.02 {
            g.cropRect = GeometryEdit.fullCrop
        }
        new.geometry = g
        setRecipe(new)
    }

    /// Async preview of the working image with only rotation/flip applied
    /// (the crop editor paints its own rect on top).
    func geometryPreview(quarterTurns: Int, flipped: Bool, completion: @escaping (UIImage?) -> Void) {
        renderQueue.async { [weak self] in
            guard let self, let base = self.workingBase else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            var g = GeometryEdit()
            g.quarterTurns = quarterTurns
            g.flippedHorizontally = flipped
            let out = EditorPipeline.applyGeometry(g, to: base)
            let ui = FilterEngine.shared.uiImage(from: out)
            DispatchQueue.main.async { completion(ui) }
        }
    }

    // MARK: Stamp / frame

    func setDateStamp(_ on: Bool) {
        var new = recipe
        new.dateStampOn = on
        setRecipe(new)
    }

    func setFrame(_ frame: FrameStyle) {
        var new = recipe
        new.frame = frame
        setRecipe(new)
    }

    // MARK: Preview rendering (coalesced)

    func scheduleRender() {
        renderGeneration += 1
        kickRenderIfNeeded()
    }

    private func kickRenderIfNeeded() {
        guard !renderInFlight, isReady else { return }
        renderInFlight = true
        let generation = renderGeneration
        let snapshot = recipe
        let live = liveStroke
        let includeStamp = activeTool != .retouch
        let date = stampDate
        renderQueue.async { [weak self] in
            guard let self, let base = self.workingBase else {
                DispatchQueue.main.async { [weak self] in self?.renderInFlight = false }
                return
            }
            let out = self.pipeline.render(
                recipe: snapshot,
                liveStroke: live,
                base: base,
                includeStamp: includeStamp,
                stampDate: date
            )
            let ui = FilterEngine.shared.uiImage(from: out)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.renderInFlight = false
                if let ui { self.previewImage = ui }
                // Recipe changed while rendering: run once more with latest state.
                if generation != self.renderGeneration { self.kickRenderIfNeeded() }
            }
        }
    }

    // MARK: Save

    func performSave(completion: @escaping (UIImage?) -> Void) {
        guard isReady, !isSaving else { return }
        isSaving = true
        let snapshot = recipe
        let date = stampDate
        renderQueue.async { [weak self] in
            guard let self, let full = self.fullResBase else {
                DispatchQueue.main.async { [weak self] in
                    self?.isSaving = false
                    self?.saveFailed = true
                    completion(nil)
                }
                return
            }
            let out = self.pipeline.render(
                recipe: snapshot,
                liveStroke: nil,
                base: full,
                includeStamp: true,
                stampDate: date
            )
            let ui = FilterEngine.shared.uiImage(from: out)
            self.pipeline.clearTransientCaches() // drop full-res masks/look
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isSaving = false
                if ui == nil { self.saveFailed = true }
                completion(ui)
            }
        }
    }
}

// MARK: - Pipeline

/// Pure CoreImage recipe renderer. All methods are invoked on the view model's
/// serial render queue, so its small caches need no locking.
final class EditorPipeline {
    private var lookCacheKey: String?
    private var lookCacheImage: CIImage?
    private var maskCache: [RetouchTool: (key: Int, mask: CIImage)] = [:]

    func clearTransientCaches() {
        lookCacheKey = nil
        lookCacheImage = nil
        maskCache.removeAll()
    }

    func render(recipe: EditRecipe, liveStroke: RetouchStroke?, base: CIImage, includeStamp: Bool, stampDate: Date) -> CIImage {
        var image = Self.applyGeometry(recipe.geometry, to: base)
        image = applyLook(recipe, to: image)
        if !recipe.adjustments.isNeutral {
            image = FilterEngine.shared.apply(recipe.adjustments, to: image).sl_movedToOrigin()
        }
        var strokes = recipe.retouchStrokes
        if let liveStroke { strokes.append(liveStroke) }
        image = applyRetouch(strokes, to: image)
        if includeStamp, recipe.dateStampOn || recipe.frame != .none {
            // Single-source stamping: a fully neutral camera model whose only
            // job is the engine's own date stamp and frame compositing.
            var camera = RetroCameraModel(
                id: "stamp-only",
                name: "Stamp",
                tagline: "Neutral presenter",
                accent: SLDesign.amber
            )
            camera.dateStampDefault = recipe.dateStampOn
            camera.frame = recipe.frame
            image = FilterEngine.shared.render(
                image,
                camera: camera,
                timestamp: recipe.dateStampOn ? stampDate : nil
            ).sl_movedToOrigin()
        }
        return image
    }

    // MARK: Geometry

    static func applyGeometry(_ g: GeometryEdit, to source: CIImage) -> CIImage {
        var image = source.sl_movedToOrigin()
        let turns = ((g.quarterTurns % 4) + 4) % 4
        for _ in 0..<turns {
            image = image.oriented(.right).sl_movedToOrigin() // 90° clockwise
        }
        if g.flippedHorizontally {
            image = image.oriented(.upMirrored).sl_movedToOrigin()
        }
        let extent = image.extent
        guard extent.width >= 2, extent.height >= 2 else { return image }

        var crop = g.cropRect.standardized.intersection(GeometryEdit.fullCrop)
        if crop.isNull || crop.width < 0.01 || crop.height < 0.01 { crop = GeometryEdit.fullCrop }
        guard crop != GeometryEdit.fullCrop else { return image }

        // Normalized top-left rect -> CoreImage bottom-left pixels.
        let pixelRect = CGRect(
            x: extent.width * crop.minX,
            y: extent.height * (1 - crop.maxY),
            width: extent.width * crop.width,
            height: extent.height * crop.height
        ).integral.intersection(extent)
        guard !pixelRect.isEmpty, pixelRect.width >= 2, pixelRect.height >= 2 else { return image }
        return image.cropped(to: pixelRect).sl_movedToOrigin()
    }

    // MARK: Look

    private func applyLook(_ recipe: EditRecipe, to image: CIImage) -> CIImage {
        guard let id = recipe.lookCameraID,
              recipe.lookStrength > 0.001,
              let camera = RetroCameraModel.all.first(where: { $0.id == id }) else { return image }

        let key = "\(id)|\(Int(image.extent.width))x\(Int(image.extent.height))|\(recipe.geometry.hashValue)"
        let filtered: CIImage
        if key == lookCacheKey, let cached = lookCacheImage {
            filtered = cached
        } else {
            var neutral = camera
            neutral.frame = .none          // frames/stamps belong to the recipe's own stamp stage
            neutral.dateStampDefault = false
            var rendered = FilterEngine.shared.render(image, camera: neutral, timestamp: nil)
            rendered = Self.matchExtent(rendered, to: image)
            lookCacheKey = key
            lookCacheImage = rendered
            filtered = rendered
        }
        if recipe.lookStrength >= 0.999 { return filtered }
        let mix = CIFilter.dissolveTransition()
        mix.inputImage = image
        mix.targetImage = filtered
        mix.time = Float(recipe.lookStrength)
        return (mix.outputImage ?? filtered).cropped(to: image.extent)
    }

    /// Some looks change extent (pixelation, safety insets); stretch back so a
    /// dissolve blend with the unfiltered image stays aligned.
    private static func matchExtent(_ image: CIImage, to reference: CIImage) -> CIImage {
        let fe = image.extent, re = reference.extent
        guard !fe.isInfinite, fe.width > 0, fe.height > 0 else { return reference }
        if fe == re { return image }
        let transform = CGAffineTransform(translationX: -fe.minX, y: -fe.minY)
            .concatenating(CGAffineTransform(scaleX: re.width / fe.width, y: re.height / fe.height))
            .concatenating(CGAffineTransform(translationX: re.minX, y: re.minY))
        return image.transformed(by: transform).cropped(to: re)
    }

    // MARK: Retouch

    private func applyRetouch(_ strokes: [RetouchStroke], to image: CIImage) -> CIImage {
        guard !strokes.isEmpty else { return image }
        let extent = image.extent
        guard extent.width >= 2, extent.height >= 2, !extent.isInfinite else { return image }
        var result = image

        for tool in RetouchTool.allCases {
            let toolStrokes = strokes.filter { $0.tool == tool }
            // Eraser-only stroke lists cannot reveal anything.
            guard toolStrokes.contains(where: { !$0.isEraser }) else { continue }
            guard let mask = cachedMask(for: tool, strokes: toolStrokes, pixelSize: extent.size) else { continue }
            let processed = Self.processedVariant(tool, of: result)
            let blend = CIFilter.blendWithMask()
            blend.inputImage = processed
            blend.backgroundImage = result
            blend.maskImage = mask
            if let out = blend.outputImage {
                result = out.cropped(to: extent)
            }
        }
        return result
    }

    private func cachedMask(for tool: RetouchTool, strokes: [RetouchStroke], pixelSize: CGSize) -> CIImage? {
        var hasher = Hasher()
        hasher.combine(strokes)
        hasher.combine(Int(pixelSize.width))
        hasher.combine(Int(pixelSize.height))
        let key = hasher.finalize()
        if let cached = maskCache[tool], cached.key == key { return cached.mask }
        guard let cg = RetouchMaskBuilder.buildMask(strokes: strokes, pixelSize: pixelSize) else { return nil }
        let mask = CIImage(cgImage: cg)
        maskCache[tool] = (key, mask)
        return mask
    }

    private static func processedVariant(_ tool: RetouchTool, of image: CIImage) -> CIImage {
        let extent = image.extent
        // Parameters referenced to a 2048px long edge so preview and full-res match.
        let scale = max(extent.width, extent.height) / 2048

        switch tool {
        case .smooth:
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = image.clampedToExtent()
            blur.radius = Float(max(1.5, 8 * scale))
            let blurred = (blur.outputImage ?? image).cropped(to: extent)
            let denoise = CIFilter.noiseReduction()
            denoise.inputImage = blurred
            denoise.noiseLevel = 0.015
            denoise.sharpness = 0.35
            return (denoise.outputImage ?? blurred).cropped(to: extent)
        case .detail:
            let sharpen = CIFilter.unsharpMask()
            sharpen.inputImage = image.clampedToExtent()
            sharpen.radius = Float(max(1.0, 3 * scale))
            sharpen.intensity = 1.8
            return (sharpen.outputImage ?? image).cropped(to: extent)
        case .brighten:
            let lift = CIFilter.exposureAdjust()
            lift.inputImage = image
            lift.ev = 0.55
            return (lift.outputImage ?? image).cropped(to: extent)
        }
    }

    // MARK: Source preparation

    static func orientedCIImage(from uiImage: UIImage) -> CIImage? {
        var ci: CIImage?
        if let direct = CIImage(image: uiImage) {
            ci = direct
        } else if let cg = uiImage.cgImage {
            ci = CIImage(cgImage: cg)
        }
        guard let ci else { return nil }
        return ci.oriented(uiImage.imageOrientation.sl_cgOrientation).sl_movedToOrigin()
    }

    static func downscaled(_ image: CIImage, longEdge: CGFloat) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, !extent.isInfinite else { return image }
        let long = max(extent.width, extent.height)
        guard long > longEdge else { return image }
        let scale = longEdge / long
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = image
        filter.scale = Float(scale)
        filter.aspectRatio = 1
        guard let out = filter.outputImage else { return image }
        return out.sl_movedToOrigin().cropped(to: out.extent.integral.intersection(out.extent))
    }

    static func rasterized(_ image: CIImage) -> CIImage? {
        let extent = image.extent.integral
        guard extent.width >= 1, extent.height >= 1, !extent.isInfinite else { return nil }
        guard let cg = FilterEngine.shared.ciContext.createCGImage(image, from: extent) else { return nil }
        return CIImage(cgImage: cg)
    }
}

// MARK: - File-private helpers (fileprivate to avoid cross-module collisions)

fileprivate extension CIImage {
    func sl_movedToOrigin() -> CIImage {
        let e = extent
        guard !e.isInfinite else { return self }
        guard e.minX != 0 || e.minY != 0 else { return self }
        return transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    }
}

fileprivate extension UIImage.Orientation {
    var sl_cgOrientation: CGImagePropertyOrientation {
        switch self {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
