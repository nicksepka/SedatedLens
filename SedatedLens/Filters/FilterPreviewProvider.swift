import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics

/// Builds a deterministic, procedural 4:3 test scene — gradient sky, sun disc,
/// horizon, ground and a few colored blocks. Used by unit tests and as the
/// source for camera-look thumbnails, so the exact same pixels come out every
/// time for a given `longEdge`.
func makeSampleSceneImage(longEdge: CGFloat) -> CIImage {
    let edge = (longEdge.isFinite && longEdge >= 16) ? longEdge : 512
    let width = edge.rounded(.down)
    let height = (edge * 0.75).rounded(.down)
    let canvas = CGRect(x: 0, y: 0, width: width, height: height)
    let horizonY = (height * 0.38).rounded(.down)

    func block(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, in rect: CGRect) -> CIImage? {
        let clipped = rect.intersection(canvas)
        guard !clipped.isEmpty else { return nil }
        return CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: clipped)
    }

    // Sky: cool blue up top falling to a warm horizon glow.
    var scene: CIImage
    let sky = CIFilter.smoothLinearGradient()
    sky.point0 = CGPoint(x: 0, y: height)
    sky.point1 = CGPoint(x: 0, y: horizonY)
    sky.color0 = CIColor(red: 0.34, green: 0.55, blue: 0.88)
    sky.color1 = CIColor(red: 0.99, green: 0.80, blue: 0.58)
    if let skyImage = sky.outputImage {
        scene = skyImage.cropped(to: canvas)
    } else {
        scene = CIImage(color: CIColor(red: 0.5, green: 0.6, blue: 0.8)).cropped(to: canvas)
    }

    // Sun disc with a soft rim — a good bloom/halation target.
    let sun = CIFilter.radialGradient()
    sun.center = CGPoint(x: width * 0.72, y: height * 0.70)
    sun.radius0 = Float(edge * 0.050)
    sun.radius1 = Float(edge * 0.085)
    sun.color0 = CIColor(red: 1.0, green: 0.89, blue: 0.55, alpha: 1)
    sun.color1 = CIColor(red: 1.0, green: 0.89, blue: 0.55, alpha: 0)
    if let sunImage = sun.outputImage {
        scene = sunImage.cropped(to: canvas).composited(over: scene)
    }

    // Ground falling off into shadow toward the bottom edge.
    let ground = CIFilter.smoothLinearGradient()
    ground.point0 = CGPoint(x: 0, y: horizonY)
    ground.point1 = CGPoint(x: 0, y: 0)
    ground.color0 = CIColor(red: 0.31, green: 0.49, blue: 0.28)
    ground.color1 = CIColor(red: 0.11, green: 0.19, blue: 0.13)
    if let groundImage = ground.outputImage {
        let groundRect = CGRect(x: 0, y: 0, width: width, height: horizonY)
        scene = groundImage.cropped(to: groundRect).composited(over: scene)
    }

    // Thin dark horizon line.
    let lineWeight = max(1, (edge / 512).rounded(.down))
    if let horizon = block(0.10, 0.14, 0.10,
                           in: CGRect(x: 0, y: horizonY - lineWeight, width: width, height: lineWeight * 2)) {
        scene = horizon.composited(over: scene)
    }

    // Colored blocks: saturation, hue-shift and white-balance references.
    let unit = edge / 100
    let swatches: [(CGFloat, CGFloat, CGFloat, CGRect)] = [
        (0.85, 0.22, 0.20, CGRect(x: unit * 10, y: unit * 6, width: unit * 14, height: unit * 20)),  // red
        (0.16, 0.45, 0.78, CGRect(x: unit * 27, y: unit * 6, width: unit * 10, height: unit * 13)),  // blue
        (0.93, 0.78, 0.25, CGRect(x: unit * 40, y: unit * 6, width: unit * 6, height: unit * 8)),    // yellow
        (0.94, 0.93, 0.90, CGRect(x: unit * 82, y: unit * 8, width: unit * 8, height: unit * 5)),    // near-white
    ]
    for (r, g, b, rect) in swatches {
        if let swatch = block(r, g, b, in: rect) {
            scene = swatch.composited(over: scene)
        }
    }

    return scene
}
