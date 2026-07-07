import XCTest
import CoreImage
import UIKit
@testable import SedatedLens

final class FilterEngineTests: XCTestCase {

    // A fixed date so cameras with date stamps render deterministically.
    private static let fixedDate = Date(timeIntervalSince1970: 820_540_800)

    // Pixel-inspection renders go through a plain context (not the engine's)
    // so these tests stay decoupled from FilterEngine's context configuration.
    private static let inspectionContext = CIContext()

    // MARK: - Every camera renders

    func testEveryCameraRendersNonNilImageWithExpectedExtent() {
        let engine = FilterEngine.shared
        let input = Self.makeQuadScene(size: 256)
        let inW = input.extent.width
        let inH = input.extent.height

        XCTAssertFalse(RetroCameraModel.all.isEmpty, "Camera roster should not be empty")

        for camera in RetroCameraModel.all {
            let output = engine.render(input, camera: camera, timestamp: Self.fixedDate)
            XCTAssertFalse(output.extent.isInfinite, "\(camera.id): render produced an infinite extent")
            guard !output.extent.isInfinite else { continue }

            let outW = output.extent.width
            let outH = output.extent.height
            switch camera.frame {
            case .none:
                // Frameless looks must preserve the input dimensions (small
                // tolerance for extent rounding after CI transforms).
                XCTAssertEqual(outW, inW, accuracy: 2, "\(camera.id): frameless width changed")
                XCTAssertEqual(outH, inH, accuracy: 2, "\(camera.id): frameless height changed")
            case .instantWhite, .filmBlack:
                // Framed looks add a border, so they may only grow.
                XCTAssertGreaterThanOrEqual(outW, inW - 0.5, "\(camera.id): framed width shrank")
                XCTAssertGreaterThanOrEqual(outH, inH - 0.5, "\(camera.id): framed height shrank")
            }

            XCTAssertNotNil(engine.uiImage(from: output), "\(camera.id): uiImage(from:) returned nil")
        }
    }

    // MARK: - Monochrome desaturation

    func testMonochromeCameraDesaturates() throws {
        // Prefer the mono camera with the least color-reintroducing character
        // (sepia toning, leaks, heavy grain) so the spread check stays fair.
        func toneScore(_ c: RetroCameraModel) -> Double {
            c.sepia + abs(c.warmth) + abs(c.tint) + c.lightLeakIntensity + 0.5 * c.grainIntensity
        }
        let candidates = RetroCameraModel.all.filter { $0.monochrome || $0.saturation <= 0.01 }
        guard let camera = candidates.min(by: { toneScore($0) < toneScore($1) }) else {
            throw XCTSkip("No monochrome camera in RetroCameraModel.all")
        }

        let input = Self.makeQuadScene(size: 256)
        let inputPixels = try XCTUnwrap(Self.renderPixels(input, context: Self.inspectionContext))
        let inputSpread = Self.averageChannelSpread(of: inputPixels)
        XCTAssertGreaterThan(inputSpread, 0.3, "Test scene should be strongly colored")

        let output = FilterEngine.shared.render(input, camera: camera, timestamp: nil)
        let outputPixels = try XCTUnwrap(Self.renderPixels(output, context: Self.inspectionContext))
        let outputSpread = Self.averageChannelSpread(of: outputPixels)

        XCTAssertLessThan(outputSpread, 0.2,
                          "\(camera.id): expected near-gray output, channel spread was \(outputSpread)")
        XCTAssertLessThan(outputSpread, inputSpread * 0.35,
                          "\(camera.id): output not meaningfully desaturated vs input")
    }

    // MARK: - Low-resolution pixelation

    func testPixelationCameraReducesHighFrequencyDetail() throws {
        let pixelCandidates = RetroCameraModel.all.filter { $0.pixelationLongEdge > 0 }
        guard let pixelCamera = pixelCandidates.min(by: { $0.pixelationLongEdge < $1.pixelationLongEdge }) else {
            throw XCTSkip("No camera with pixelationLongEdge > 0")
        }

        // "Straight" baseline: the least detail-destroying frameless-or-framed
        // camera without pixelation.
        func softnessScore(_ c: RetroCameraModel) -> Double {
            2 * c.softFocus + c.bloomIntensity + c.jpegCrunch + c.grainIntensity
                + c.lightLeakIntensity + (c.scanlines ? 1 : 0) + 0.1 * c.chromaticAberration
        }
        let straightCandidates = RetroCameraModel.all.filter { $0.pixelationLongEdge == 0 }
        guard let straightCamera = straightCandidates.min(by: { softnessScore($0) < softnessScore($1) }) else {
            throw XCTSkip("No camera without pixelation to use as a baseline")
        }

        // 2px checkerboard at 1024px: well above typical pixelation targets,
        // so the downsample must visibly destroy the pattern.
        let board = try XCTUnwrap(Self.makeCheckerboard(size: 1024, squareWidth: 2))
        let engine = FilterEngine.shared

        let pixelOutput = engine.render(board, camera: pixelCamera, timestamp: nil)
        let straightOutput = engine.render(board, camera: straightCamera, timestamp: nil)

        let pixelBuffer = try XCTUnwrap(Self.renderPixels(pixelOutput, context: Self.inspectionContext))
        let straightBuffer = try XCTUnwrap(Self.renderPixels(straightOutput, context: Self.inspectionContext))

        let pixelDelta = Self.centralNeighborDelta(of: pixelBuffer)
        let straightDelta = Self.centralNeighborDelta(of: straightBuffer)

        XCTAssertGreaterThan(straightDelta, 0.05,
                             "\(straightCamera.id): baseline camera should keep some checkerboard detail")
        // Loose factor: pixelation should clearly beat the baseline at
        // removing 2px detail even with grain/artifacts on top.
        XCTAssertLessThan(pixelDelta, straightDelta * 0.8,
                          "\(pixelCamera.id): expected less high-frequency detail than \(straightCamera.id) "
                          + "(pixel \(pixelDelta) vs straight \(straightDelta))")
    }

    // MARK: - Editor adjustments

    func testNeutralAdjustmentsAreIdentity() throws {
        let input = Self.makeQuadScene(size: 256)
        let output = FilterEngine.shared.apply(.neutral, to: input)

        let a = try XCTUnwrap(Self.renderPixels(input, context: Self.inspectionContext))
        let b = try XCTUnwrap(Self.renderPixels(output, context: Self.inspectionContext))
        XCTAssertEqual(a.width, b.width)
        XCTAssertEqual(a.height, b.height)
        guard a.width == b.width, a.height == b.height else { return }

        var maxDiff = 0
        for i in 0..<min(a.data.count, b.data.count) {
            maxDiff = max(maxDiff, abs(Int(a.data[i]) - Int(b.data[i])))
        }
        XCTAssertLessThanOrEqual(maxDiff, 1, "apply(.neutral) must not alter pixels")
    }

    func testExposureAdjustmentBrightens() throws {
        let rect = CGRect(x: 0, y: 0, width: 256, height: 256)
        let gray = CIImage(color: CIColor(red: 0.42, green: 0.42, blue: 0.42)).cropped(to: rect)

        var adjustments = EditAdjustments.neutral
        adjustments.exposure = 0.8
        let output = FilterEngine.shared.apply(adjustments, to: gray)

        let inputPixels = try XCTUnwrap(Self.renderPixels(gray, context: Self.inspectionContext))
        let outputPixels = try XCTUnwrap(Self.renderPixels(output, context: Self.inspectionContext))

        XCTAssertGreaterThan(outputPixels.meanLuminance, inputPixels.meanLuminance + 0.02,
                             "Exposure +0.8 should raise mean luminance "
                             + "(in \(inputPixels.meanLuminance), out \(outputPixels.meanLuminance))")
    }

    // MARK: - JPEG encoding

    func testJPEGDataIsDecodable() throws {
        let input = Self.makeQuadScene(size: 256)
        let data = try XCTUnwrap(FilterEngine.shared.jpegData(from: input, quality: 0.9))
        XCTAssertFalse(data.isEmpty)
        let decoded = try XCTUnwrap(UIImage(data: data), "jpegData output should decode via UIImage")
        XCTAssertGreaterThan(decoded.size.width, 0)
        XCTAssertGreaterThan(decoded.size.height, 0)
    }
}

// MARK: - Deterministic synthetic images

private extension FilterEngineTests {

    /// Four saturated quadrants over a gray base — deterministic and colorful.
    static func makeQuadScene(size: CGFloat) -> CIImage {
        let half = size / 2
        func patch(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ rect: CGRect) -> CIImage {
            CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: rect)
        }
        let full = CGRect(x: 0, y: 0, width: size, height: size)
        let base = patch(0.5, 0.5, 0.5, full)
        let red = patch(0.9, 0.1, 0.1, CGRect(x: 0, y: half, width: half, height: half))
        let green = patch(0.1, 0.8, 0.2, CGRect(x: half, y: half, width: half, height: half))
        let blue = patch(0.15, 0.3, 0.9, CGRect(x: 0, y: 0, width: half, height: half))
        return red
            .composited(over: green)
            .composited(over: blue)
            .composited(over: base)
            .cropped(to: full)
    }

    static func makeCheckerboard(size: CGFloat, squareWidth: CGFloat) -> CIImage? {
        let filter = CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputCenter": CIVector(x: 0, y: 0),
            "inputColor0": CIColor(red: 0, green: 0, blue: 0),
            "inputColor1": CIColor(red: 1, green: 1, blue: 1),
            "inputWidth": squareWidth,
            "inputSharpness": 1.0,
        ])
        return filter?.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
    }
}

// MARK: - Pixel inspection

private struct PixelBuffer {
    let width: Int
    let height: Int
    let data: [UInt8] // RGBA8, sRGB

    func rgb(x: Int, y: Int) -> (r: Double, g: Double, b: Double) {
        let i = (y * width + x) * 4
        return (Double(data[i]) / 255, Double(data[i + 1]) / 255, Double(data[i + 2]) / 255)
    }

    func luminance(x: Int, y: Int) -> Double {
        let p = rgb(x: x, y: y)
        return 0.299 * p.r + 0.587 * p.g + 0.114 * p.b
    }

    var meanLuminance: Double {
        guard width > 0, height > 0 else { return 0 }
        var total = 0.0
        for y in 0..<height {
            for x in 0..<width {
                total += luminance(x: x, y: y)
            }
        }
        return total / Double(width * height)
    }
}

private extension FilterEngineTests {

    static func renderPixels(_ image: CIImage, context: CIContext) -> PixelBuffer? {
        let rect = image.extent.integral
        guard !rect.isInfinite, !rect.isEmpty,
              rect.width <= 4096, rect.height <= 4096,
              let cgImage = context.createCGImage(image, from: rect)
        else { return nil }

        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress,
                  let cgContext = CGContext(data: base,
                                            width: width,
                                            height: height,
                                            bitsPerComponent: 8,
                                            bytesPerRow: width * 4,
                                            space: colorSpace,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            cgContext.interpolationQuality = .none
            cgContext.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? PixelBuffer(width: width, height: height, data: bytes) : nil
    }

    /// Average max-min RGB spread over a 3x3 grid of interior sample points.
    /// Interior fractions keep the samples inside any frame border.
    static func averageChannelSpread(of buffer: PixelBuffer) -> Double {
        let fractions: [Double] = [0.3, 0.5, 0.7]
        var total = 0.0
        var count = 0
        for fy in fractions {
            for fx in fractions {
                let x = min(buffer.width - 1, max(0, Int(Double(buffer.width) * fx)))
                let y = min(buffer.height - 1, max(0, Int(Double(buffer.height) * fy)))
                let p = buffer.rgb(x: x, y: y)
                total += max(p.r, max(p.g, p.b)) - min(p.r, min(p.g, p.b))
                count += 1
            }
        }
        return count > 0 ? total / Double(count) : 0
    }

    /// Mean absolute luminance difference between horizontal neighbors in the
    /// central quarter of the buffer (avoids frames, leaks and vignettes).
    static func centralNeighborDelta(of buffer: PixelBuffer) -> Double {
        guard buffer.width >= 8, buffer.height >= 8 else { return 0 }
        let regionW = max(4, buffer.width / 4)
        let regionH = max(4, buffer.height / 4)
        let x0 = (buffer.width - regionW) / 2
        let y0 = (buffer.height - regionH) / 2
        var total = 0.0
        var count = 0
        for y in y0..<(y0 + regionH) {
            for x in x0..<(x0 + regionW - 1) {
                total += abs(buffer.luminance(x: x + 1, y: y) - buffer.luminance(x: x, y: y))
                count += 1
            }
        }
        return count > 0 ? total / Double(count) : 0
    }
}
