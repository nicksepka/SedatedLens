import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Metal
import ImageIO

/// The render engine behind every camera look. The pipeline is a lazy chain of
/// CIImage operations — nothing is materialized until the caller renders through
/// `ciContext` (the single exception is `jpegCrunch`, which needs a real encode).
final class FilterEngine {

    static let shared = FilterEngine()

    let ciContext: CIContext

    private init() {
        if let device = MTLCreateSystemDefaultDevice() {
            // One-shot photo renders: caching intermediates only wastes memory.
            ciContext = CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
        } else {
            ciContext = CIContext(options: nil)
        }
    }

    // MARK: - Camera look rendering

    func render(_ input: CIImage, camera: RetroCameraModel, timestamp: Date?) -> CIImage {
        let extent = input.extent
        guard !extent.isInfinite, !extent.isEmpty,
              extent.width.isFinite, extent.height.isFinite else { return input }

        let longEdge = max(extent.width, extent.height)
        // All pixel-dimension parameters are specified at a 2048px long edge.
        let sizeScale = longEdge / 2048

        var image = input

        if abs(camera.exposure) > 0.001 {
            image = exposed(image, ev: camera.exposure)
        }
        image = whiteBalanced(image, warmth: camera.warmth, tint: camera.tint)
        if abs(camera.contrast - 1) > 0.001 || abs(camera.saturation - 1) > 0.001 {
            image = colorControlled(image, contrast: camera.contrast, saturation: camera.saturation)
        }
        if camera.sepia > 0.001 {
            let filter = CIFilter.sepiaTone()
            filter.inputImage = image
            filter.intensity = Float(clamp(camera.sepia, 0, 1))
            image = filter.outputImage ?? image
        }
        if camera.monochrome {
            let filter = CIFilter.photoEffectMono()
            filter.inputImage = image
            image = filter.outputImage ?? image
        }
        if camera.fadeBlacks > 0.001 {
            image = blackFaded(image, amount: clamp(camera.fadeBlacks, 0, 1))
        }
        if camera.softFocus > 0.001 {
            image = softFocused(image, radius: camera.softFocus * sizeScale)
        }
        if camera.bloomIntensity > 0.001 {
            image = bloomed(image, intensity: clamp(camera.bloomIntensity, 0, 1), sizeScale: sizeScale)
        }
        if camera.chromaticAberration > 0.001 {
            image = chromaticAberrated(image, offset: camera.chromaticAberration * sizeScale)
        }
        if camera.pixelationLongEdge >= 8, CGFloat(camera.pixelationLongEdge) < longEdge {
            image = pixelated(image, targetLongEdge: CGFloat(camera.pixelationLongEdge), longEdge: longEdge)
        }
        if camera.jpegCrunch > 0.001 {
            image = jpegCrunched(image, amount: clamp(camera.jpegCrunch, 0, 1))
        }
        if camera.scanlines {
            image = scanlined(image, sizeScale: sizeScale)
        }
        if camera.grainIntensity > 0.001 {
            image = grained(image, intensity: clamp(camera.grainIntensity, 0, 1), sizeScale: sizeScale)
        }
        if camera.lightLeakIntensity > 0.001 {
            image = lightLeaked(image, cameraID: camera.id, intensity: clamp(camera.lightLeakIntensity, 0, 1))
        }
        if camera.vignetteIntensity > 0.001 {
            image = vignetted(image, intensity: clamp(camera.vignetteIntensity, 0, 1))
        }
        if let timestamp {
            image = dateStamped(image, date: timestamp)
        }
        image = framed(image, style: camera.frame)

        return image
    }

    // MARK: - Editor adjustments

    func apply(_ adjustments: EditAdjustments, to input: CIImage) -> CIImage {
        guard !adjustments.isNeutral else { return input }
        let extent = input.extent
        guard !extent.isInfinite, !extent.isEmpty,
              extent.width.isFinite, extent.height.isFinite else { return input }

        let longEdge = max(extent.width, extent.height)
        let sizeScale = longEdge / 2048

        var image = input

        if abs(adjustments.exposure) > 0.001 {
            image = exposed(image, ev: adjustments.exposure * 1.5)
        }
        if abs(adjustments.contrast) > 0.001 || abs(adjustments.saturation) > 0.001 {
            // Asymmetric contrast range so -1...1 maps onto 0.75...1.35 with 0 = neutral.
            let c = adjustments.contrast
            let contrast = c >= 0 ? 1 + 0.35 * c : 1 + 0.25 * c
            let saturation = clamp(1 + adjustments.saturation, 0, 2)
            image = colorControlled(image, contrast: contrast, saturation: saturation)
        }
        image = whiteBalanced(image, warmth: adjustments.warmth, tint: adjustments.tint)

        if adjustments.highlights < -0.001 || abs(adjustments.shadows) > 0.001 {
            let filter = CIFilter.highlightShadowAdjust()
            filter.inputImage = image
            // highlightAmount 1 = neutral, 0.3 = full recovery at highlights == -1.
            filter.highlightAmount = Float(1 - 0.7 * max(0, -adjustments.highlights))
            filter.shadowAmount = Float(clamp(adjustments.shadows, -1, 1) * 0.7)
            image = filter.outputImage ?? image
        }
        if adjustments.highlights > 0.001 {
            // CIHighlightShadowAdjust cannot push highlights up, so brighten the
            // upper tones with a gentle curve instead.
            let filter = CIFilter.toneCurve()
            filter.inputImage = image
            filter.point0 = CGPoint(x: 0, y: 0)
            filter.point1 = CGPoint(x: 0.25, y: 0.25)
            filter.point2 = CGPoint(x: 0.5, y: 0.5)
            filter.point3 = CGPoint(x: 0.75, y: 0.75 + 0.10 * adjustments.highlights)
            filter.point4 = CGPoint(x: 1, y: 1)
            image = filter.outputImage ?? image
        }
        if adjustments.sharpness > 0.001 {
            let filter = CIFilter.sharpenLuminance()
            filter.inputImage = image
            filter.sharpness = Float(clamp(adjustments.sharpness, 0, 1) * 0.9)
            image = filter.outputImage ?? image
        }
        if adjustments.vignette > 0.001 {
            image = vignetted(image, intensity: clamp(adjustments.vignette, 0, 1) * 0.9)
        }
        if adjustments.grain > 0.001 {
            image = grained(image, intensity: clamp(adjustments.grain, 0, 1), sizeScale: sizeScale)
        }
        return image
    }

    // MARK: - Output

    func uiImage(from image: CIImage) -> UIImage? {
        let extent = image.extent
        guard !extent.isInfinite, !extent.isEmpty,
              extent.width.isFinite, extent.height.isFinite else { return nil }
        guard let cgImage = ciContext.createCGImage(image, from: extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    func jpegData(from image: CIImage, quality: CGFloat) -> Data? {
        let extent = image.extent
        guard !extent.isInfinite, !extent.isEmpty,
              extent.width.isFinite, extent.height.isFinite else { return nil }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let qualityKey = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        let options: [CIImageRepresentationOption: Any] = [qualityKey: clamp(quality, 0.01, 1.0)]
        return ciContext.jpegRepresentation(of: image.settingAlphaOne(in: extent),
                                            colorSpace: colorSpace,
                                            options: options)
    }

    // MARK: - Tone helpers

    private func exposed(_ input: CIImage, ev: Double) -> CIImage {
        let filter = CIFilter.exposureAdjust()
        filter.inputImage = input
        filter.ev = Float(ev)
        return filter.outputImage ?? input
    }

    private func whiteBalanced(_ input: CIImage, warmth: Double, tint: Double) -> CIImage {
        guard abs(warmth) > 0.001 || abs(tint) > 0.001 else { return input }
        let filter = CIFilter.temperatureAndTint()
        filter.inputImage = input
        filter.neutral = CIVector(x: 6500, y: 0)
        // warmth -1...1 -> 4500...8500K around a 6500K neutral; tint shifts green/magenta.
        filter.targetNeutral = CIVector(x: 6500 + CGFloat(clamp(warmth, -1, 1)) * 2000,
                                        y: CGFloat(clamp(tint, -1, 1)) * 40)
        return filter.outputImage ?? input
    }

    private func colorControlled(_ input: CIImage, contrast: Double, saturation: Double) -> CIImage {
        let filter = CIFilter.colorControls()
        filter.inputImage = input
        filter.brightness = 0
        filter.contrast = Float(clamp(contrast, 0.25, 4))
        filter.saturation = Float(clamp(saturation, 0, 2))
        return filter.outputImage ?? input
    }

    private func blackFaded(_ input: CIImage, amount: Double) -> CIImage {
        let f = CGFloat(amount)
        let filter = CIFilter.toneCurve()
        filter.inputImage = input
        // Lift the black point and roll the highlights off slightly, like aged film.
        filter.point0 = CGPoint(x: 0, y: 0.15 * f)
        filter.point1 = CGPoint(x: 0.25, y: 0.25 + 0.08 * f)
        filter.point2 = CGPoint(x: 0.5, y: 0.5 + 0.03 * f)
        filter.point3 = CGPoint(x: 0.75, y: 0.75)
        filter.point4 = CGPoint(x: 1, y: 1 - 0.04 * f)
        return filter.outputImage ?? input
    }

    // MARK: - Optics helpers

    private func softFocused(_ input: CIImage, radius: CGFloat) -> CIImage {
        guard radius > 0.05 else { return input }
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = input.clampedToExtent()
        blur.radius = Float(radius)
        guard let blurred = blur.outputImage?.cropped(to: input.extent) else { return input }
        // Blend the blurred pass back over the sharp image: a veil, not a smear.
        let mix = CIFilter.dissolveTransition()
        mix.inputImage = input
        mix.targetImage = blurred
        mix.time = 0.5
        return (mix.outputImage ?? input).cropped(to: input.extent)
    }

    private func bloomed(_ input: CIImage, intensity: Double, sizeScale: CGFloat) -> CIImage {
        let filter = CIFilter.bloom()
        filter.inputImage = input.clampedToExtent()
        filter.intensity = Float(intensity * 0.9)
        filter.radius = Float((6 + 14 * intensity) * sizeScale)
        return (filter.outputImage ?? input).cropped(to: input.extent)
    }

    private func chromaticAberrated(_ input: CIImage, offset: CGFloat) -> CIImage {
        guard abs(offset) > 0.05 else { return input }
        let base = input.clampedToExtent()

        func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, alpha: CGFloat, of image: CIImage) -> CIImage {
            image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            ])
        }

        // Alpha rides on the green pass only, so the additive recomposite stays at 1.
        let red = channel(1, 0, 0, alpha: 0, of: base)
            .transformed(by: CGAffineTransform(translationX: offset, y: 0))
        let green = channel(0, 1, 0, alpha: 1, of: base)
        let blue = channel(0, 0, 1, alpha: 0, of: base)
            .transformed(by: CGAffineTransform(translationX: -offset, y: 0))

        return added(added(red, green), blue).cropped(to: input.extent)
    }

    private func added(_ top: CIImage, _ bottom: CIImage) -> CIImage {
        let filter = CIFilter.additionCompositing()
        filter.inputImage = top
        filter.backgroundImage = bottom
        return filter.outputImage ?? bottom
    }

    // MARK: - Digital degradation helpers

    private func pixelated(_ input: CIImage, targetLongEdge: CGFloat, longEdge: CGFloat) -> CIImage {
        let scale = targetLongEdge / longEdge
        guard scale > 0, scale < 1 else { return input }
        let down = CIFilter.lanczosScaleTransform()
        down.inputImage = input
        down.scale = Float(scale)
        down.aspectRatio = 1
        guard let small = down.outputImage else { return input }
        // Nearest sampling on the way back up keeps the big square pixels.
        let up = small.samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
        return up.clampedToExtent().cropped(to: input.extent)
    }

    private func jpegCrunched(_ input: CIImage, amount: Double) -> CIImage {
        // The only eager step in the pipeline: a real encode/decode round-trip
        // so the artifacts are genuine 8x8 block DCT damage.
        let quality = 0.85 + (0.08 - 0.85) * CGFloat(amount)
        guard let data = jpegData(from: input, quality: quality),
              let reloaded = CIImage(data: data) else { return input }
        let dx = input.extent.origin.x - reloaded.extent.origin.x
        let dy = input.extent.origin.y - reloaded.extent.origin.y
        return reloaded.transformed(by: CGAffineTransform(translationX: dx, y: dy))
    }

    private func scanlined(_ input: CIImage, sizeScale: CGFloat) -> CIImage {
        let thickness = max(1, 2 * sizeScale)
        let stripes = CIFilter.stripesGenerator()
        stripes.center = .zero
        stripes.color0 = CIColor(red: 1, green: 1, blue: 1)
        stripes.color1 = CIColor(red: 0.86, green: 0.86, blue: 0.88)
        stripes.width = Float(thickness)
        stripes.sharpness = 0.4
        guard let vertical = stripes.outputImage else { return input }
        // The generator varies along x; rotate a quarter turn for horizontal lines.
        let horizontal = vertical
            .transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
            .cropped(to: input.extent)
        let blend = CIFilter.multiplyBlendMode()
        blend.inputImage = horizontal
        blend.backgroundImage = input
        return (blend.outputImage ?? input).cropped(to: input.extent)
    }

    // MARK: - Texture helpers

    private func grained(_ input: CIImage, intensity: Double, sizeScale: CGFloat) -> CIImage {
        guard let noise = CIFilter.randomGenerator().outputImage else { return input }
        // Compress the noise around mid gray so soft-light averages to identity.
        let amplitude = CGFloat(0.6 * intensity)
        let mid = 0.5 - amplitude / 2
        let mono = noise.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: amplitude, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: amplitude, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: amplitude, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: mid, y: mid, z: mid, w: 1),
        ])
        let grainScale = max(1, 1.6 * sizeScale)
        let sized = mono
            .transformed(by: CGAffineTransform(scaleX: grainScale, y: grainScale))
            .cropped(to: input.extent)
        let blend = CIFilter.softLightBlendMode()
        blend.inputImage = sized
        blend.backgroundImage = input
        return (blend.outputImage ?? input).cropped(to: input.extent)
    }

    private func lightLeaked(_ input: CIImage, cameraID: String, intensity: Double) -> CIImage {
        let extent = input.extent
        let longEdge = max(extent.width, extent.height)
        guard longEdge > 0 else { return input }

        // Deterministic per-camera signature leak; String.hashValue is randomized
        // per launch, so use a stable FNV-1a hash instead.
        let hash = stableHash(cameraID)
        let corner = Int(hash % 4)
        let palette: [(CGFloat, CGFloat, CGFloat)] = [
            (1.00, 0.45, 0.12),  // tangerine
            (1.00, 0.25, 0.30),  // hot red
            (1.00, 0.72, 0.22),  // amber
            (0.95, 0.32, 0.55),  // magenta haze
        ]
        let tone = palette[Int((hash >> 2) % UInt64(palette.count))]
        let radiusFactor = 0.55 + CGFloat((hash >> 5) % 40) / 100  // 0.55...0.94
        let hasSecondLeak = (hash >> 11) % 2 == 0

        let corners = [
            CGPoint(x: extent.minX, y: extent.minY),
            CGPoint(x: extent.maxX, y: extent.minY),
            CGPoint(x: extent.maxX, y: extent.maxY),
            CGPoint(x: extent.minX, y: extent.maxY),
        ]
        let origin = corners[corner]
        let towardCenter = CGPoint(x: extent.midX - origin.x, y: extent.midY - origin.y)

        var image = input

        let radial = CIFilter.radialGradient()
        // Push the hot spot slightly off-canvas so only the falloff shows.
        radial.center = CGPoint(x: origin.x - towardCenter.x * 0.12,
                                y: origin.y - towardCenter.y * 0.12)
        radial.radius0 = 0
        radial.radius1 = Float(radiusFactor * longEdge)
        radial.color0 = CIColor(red: tone.0, green: tone.1, blue: tone.2, alpha: CGFloat(0.85 * intensity))
        radial.color1 = CIColor(red: tone.0, green: tone.1, blue: tone.2, alpha: 0)
        if let leak = radial.outputImage {
            let blend = CIFilter.screenBlendMode()
            blend.inputImage = leak.cropped(to: extent)
            blend.backgroundImage = image
            image = (blend.outputImage ?? image).cropped(to: extent)
        }

        if hasSecondLeak {
            let linear = CIFilter.smoothLinearGradient()
            linear.point0 = origin
            linear.point1 = CGPoint(x: origin.x + towardCenter.x * 0.6,
                                    y: origin.y + towardCenter.y * 0.6)
            linear.color0 = CIColor(red: tone.0, green: min(1, tone.1 + 0.15), blue: tone.2,
                                    alpha: CGFloat(0.35 * intensity))
            linear.color1 = CIColor(red: tone.0, green: tone.1, blue: tone.2, alpha: 0)
            if let streak = linear.outputImage {
                let blend = CIFilter.screenBlendMode()
                blend.inputImage = streak.cropped(to: extent)
                blend.backgroundImage = image
                image = (blend.outputImage ?? image).cropped(to: extent)
            }
        }
        return image
    }

    private func vignetted(_ input: CIImage, intensity: Double) -> CIImage {
        let filter = CIFilter.vignette()
        filter.inputImage = input
        filter.intensity = Float(intensity * 1.7)
        filter.radius = 1.8
        return filter.outputImage ?? input
    }

    // MARK: - Date stamp

    private func dateStamped(_ input: CIImage, date: Date) -> CIImage {
        let extent = input.extent
        let longEdge = max(extent.width, extent.height)
        guard longEdge >= 64 else { return input }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM dd ''yy"  // 07 06 '26
        let text = formatter.string(from: date)

        let fontSize = longEdge / 22
        let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        let amber = UIColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 0.92)
        let glow = NSShadow()
        glow.shadowColor = UIColor(red: 1.0, green: 0.45, blue: 0.05, alpha: 0.85)
        glow.shadowOffset = .zero
        glow.shadowBlurRadius = fontSize * 0.28

        let glowAttributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: amber, .shadow: glow]
        let coreAttributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: amber]

        let textSize = (text as NSString).size(withAttributes: coreAttributes)
        let pad = fontSize * 0.6  // room for the glow to breathe
        let canvasSize = CGSize(width: ceil(textSize.width + pad * 2),
                                height: ceil(textSize.height + pad * 2))
        guard canvasSize.width > 0, canvasSize.height > 0 else { return input }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1  // stamp size is specified in image pixels, not screen points
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        let stampUIImage = renderer.image { _ in
            let at = CGPoint(x: pad, y: pad)
            (text as NSString).draw(at: at, withAttributes: glowAttributes)  // halo pass
            (text as NSString).draw(at: at, withAttributes: glowAttributes)  // doubled for punch
            (text as NSString).draw(at: at, withAttributes: coreAttributes)  // crisp core
        }
        guard let stamp = CIImage(image: stampUIImage) else { return input }

        let margin = longEdge / 28
        let translated = stamp.transformed(by: CGAffineTransform(
            translationX: extent.maxX - canvasSize.width - margin + pad,
            y: extent.minY + margin - pad))
        return translated.composited(over: input).cropped(to: extent)
    }

    // MARK: - Frames

    private func framed(_ input: CIImage, style: FrameStyle) -> CIImage {
        let extent = input.extent
        let longEdge = max(extent.width, extent.height)
        guard longEdge > 0 else { return input }

        let side: CGFloat
        let top: CGFloat
        let bottom: CGFloat
        let paper: CIColor
        switch style {
        case .none:
            return input
        case .instantWhite:
            side = longEdge * 0.05
            top = longEdge * 0.05
            bottom = longEdge * 0.16
            paper = CIColor(red: 0.97, green: 0.96, blue: 0.93)
        case .filmBlack:
            side = longEdge * 0.025
            top = longEdge * 0.025
            bottom = longEdge * 0.025
            paper = CIColor(red: 0.05, green: 0.05, blue: 0.06)
        }

        let canvas = CGRect(x: 0, y: 0,
                            width: extent.width + side * 2,
                            height: extent.height + top + bottom)
        let background = CIImage(color: paper).cropped(to: canvas)
        // Normalize the photo's origin, then seat it inside the border
        // (bottom border sits at low y in Core Image coordinates).
        let placed = input.transformed(by: CGAffineTransform(
            translationX: -extent.origin.x + side,
            y: -extent.origin.y + bottom))
        return placed.composited(over: background).cropped(to: canvas)
    }

    // MARK: - Utilities

    private func stableHash(_ string: String) -> UInt64 {
        // FNV-1a: stable across launches, unlike Hasher-based hashValue.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in string.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return hash
    }

    private func clamp<T: Comparable>(_ value: T, _ low: T, _ high: T) -> T {
        min(max(value, low), high)
    }
}
