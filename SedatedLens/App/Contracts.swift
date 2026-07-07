import SwiftUI
import CoreImage
import UIKit

// MARK: - Design tokens
// Shared visual language: dark hardware-inspired chrome, warm cream text,
// amber "digital date stamp" accent.
enum SLDesign {
    static let bg = Color(red: 0.06, green: 0.06, blue: 0.07)
    static let surface = Color(red: 0.12, green: 0.12, blue: 0.14)
    static let surfaceHi = Color(red: 0.18, green: 0.18, blue: 0.21)
    static let cream = Color(red: 0.96, green: 0.93, blue: 0.86)
    static let creamDim = Color(red: 0.96, green: 0.93, blue: 0.86).opacity(0.55)
    static let amber = Color(red: 1.0, green: 0.62, blue: 0.16)
    static let danger = Color(red: 0.95, green: 0.30, blue: 0.25)

    static func panelFont(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
    static func stampFont(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .monospaced)
    }
}

// MARK: - Retro camera looks
enum FrameStyle: String, Hashable, Codable {
    case none
    case instantWhite   // thick white instant-print border, larger at bottom
    case filmBlack      // thin black film rebate border
}

/// A "camera body" the user can shoot with. Purely parametric — FilterEngine
/// interprets these values, so every look is procedural and original.
struct RetroCameraModel: Identifiable, Equatable, Hashable {
    let id: String
    let name: String
    let tagline: String
    let accent: Color

    // Tone
    var exposure: Double = 0          // EV bias
    var contrast: Double = 1.0        // 1 = neutral
    var saturation: Double = 1.0      // 1 = neutral, 0 = mono
    var warmth: Double = 0            // -1 cool ... 1 warm
    var tint: Double = 0              // -1 green ... 1 magenta
    var sepia: Double = 0             // 0...1
    var monochrome: Bool = false
    var fadeBlacks: Double = 0        // 0...1 lifted-blacks film fade

    // Optics / texture
    var bloomIntensity: Double = 0    // halation glow 0...1
    var softFocus: Double = 0         // gaussian radius in px at 2048 long edge
    var vignetteIntensity: Double = 0 // 0...1
    var grainIntensity: Double = 0    // 0...1
    var lightLeakIntensity: Double = 0// 0...1
    var chromaticAberration: Double = 0 // px offset at 2048 long edge

    // Digital degradation
    var pixelationLongEdge: Double = 0 // 0 = off, else downsample long edge to N px (e.g. 640 = 0.3MP)
    var jpegCrunch: Double = 0         // 0...1 recompression artifact strength
    var scanlines: Bool = false

    // Presentation
    var dateStampDefault: Bool = false
    var frame: FrameStyle = .none
}

// MARK: - Editor adjustments
struct EditAdjustments: Equatable {
    var exposure: Double = 0      // -1...1
    var contrast: Double = 0      // -1...1
    var saturation: Double = 0    // -1...1
    var warmth: Double = 0        // -1...1
    var tint: Double = 0          // -1...1
    var highlights: Double = 0    // -1...1
    var shadows: Double = 0       // -1...1
    var sharpness: Double = 0     //  0...1
    var vignette: Double = 0      //  0...1
    var grain: Double = 0         //  0...1

    static let neutral = EditAdjustments()
    var isNeutral: Bool { self == .neutral }
}

// MARK: - Saved photos
struct SavedPhoto: Identifiable, Equatable, Hashable {
    let id: UUID
    let url: URL
    let createdAt: Date
    let cameraID: String?
}

// MARK: - Watch link
/// iOS-side bridge to the watch companion. Implemented by PhoneSessionManager
/// (Connectivity module); consumed by the camera screen.
protocol WatchLinking: AnyObject {
    /// Fired on the main thread when the watch asks for a photo.
    /// The Int is the requested self-timer duration in seconds (0, 3 or 10).
    var onRemoteCapture: ((Int) -> Void)? { get set }
    var isReachable: Bool { get }
    func activate()
    /// Small JPEG of the live viewfinder, throttled by the caller.
    func sendViewfinderFrame(_ jpegData: Data)
    /// Small JPEG confirming what was just captured.
    func notifyCaptureCompleted(thumbnail jpegData: Data)
}
