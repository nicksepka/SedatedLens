import SwiftUI

// The full stable of camera bodies. Every look is purely parametric — the
// FilterEngine synthesizes all texture (grain, leaks, scanlines) procedurally,
// so nothing here references or resembles any real product.
extension RetroCameraModel {

    static let all: [RetroCameraModel] = [

        // A do-nothing baseline so users always have an honest camera.
        RetroCameraModel(
            id: "plainlight",
            name: "Plainlight",
            tagline: "No look. Just the light you saw.",
            accent: Color(red: 0.74, green: 0.77, blue: 0.82)
        ),

        // Dreamy 35mm film.
        RetroCameraModel(
            id: "meridian35",
            name: "Meridian 35",
            tagline: "Drugstore film with sun in the emulsion.",
            accent: Color(red: 0.93, green: 0.38, blue: 0.29),
            contrast: 1.06,
            saturation: 0.94,
            warmth: 0.35,
            fadeBlacks: 0.18,
            bloomIntensity: 0.5,
            softFocus: 1.5,
            vignetteIntensity: 0.18,
            grainIntensity: 0.35,
            lightLeakIntensity: 0.35,
            dateStampDefault: true,
            frame: .filmBlack
        ),

        // Lo-fi early-2000s 0.3-megapixel digicam.
        RetroCameraModel(
            id: "pixelbrick03",
            name: "Pixelbrick 03",
            tagline: "Point, shoot, crunch. 2003 forever.",
            accent: Color(red: 0.22, green: 0.76, blue: 0.84),
            exposure: 0.1,
            contrast: 1.22,
            saturation: 1.1,
            warmth: -0.3,
            pixelationLongEdge: 640,
            jpegCrunch: 0.75,
            dateStampDefault: true
        ),

        // Clean, cool CCD compact.
        RetroCameraModel(
            id: "glacierccd",
            name: "Glacier CCD",
            tagline: "Crisp cyan whites, straight off the sensor.",
            accent: Color(red: 0.55, green: 0.79, blue: 0.96),
            contrast: 1.08,
            saturation: 1.05,
            warmth: -0.18,
            tint: -0.06,
            vignetteIntensity: 0.15
        ),

        // Instant-print pastel.
        RetroCameraModel(
            id: "sundropinstant",
            name: "Sundrop Instant",
            tagline: "Shake-it pastel prints, soft where it counts.",
            accent: Color(red: 0.98, green: 0.62, blue: 0.72),
            exposure: 0.15,
            contrast: 0.92,
            saturation: 0.8,
            warmth: 0.15,
            fadeBlacks: 0.3,
            softFocus: 0.8,
            vignetteIntensity: 0.2,
            frame: .instantWhite
        ),

        // Worn camcorder tape.
        RetroCameraModel(
            id: "rewind87",
            name: "Rewind '87",
            tagline: "Tracking-adjusted memories on tired tape.",
            accent: Color(red: 0.63, green: 0.45, blue: 0.93),
            contrast: 0.95,
            saturation: 0.72,
            warmth: 0.05,
            softFocus: 1.2,
            grainIntensity: 0.15,
            chromaticAberration: 2.5,
            scanlines: true
        ),

        // Moody black & white.
        RetroCameraModel(
            id: "nocturnemono",
            name: "Nocturne Mono",
            tagline: "Heavy grain, deep shadows, no apologies.",
            accent: Color(red: 0.72, green: 0.72, blue: 0.75),
            exposure: -0.05,
            contrast: 1.3,
            monochrome: true,
            fadeBlacks: 0.05,
            vignetteIntensity: 0.5,
            grainIntensity: 0.6
        ),

        // Sun-bleached expired film.
        RetroCameraModel(
            id: "bleachsummer",
            name: "Bleach Summer",
            tagline: "A roll that spent five Julys in the glovebox.",
            accent: Color(red: 0.96, green: 0.83, blue: 0.42),
            exposure: 0.2,
            contrast: 0.85,
            saturation: 0.75,
            warmth: 0.5,
            sepia: 0.15,
            fadeBlacks: 0.45,
            grainIntensity: 0.3,
            lightLeakIntensity: 0.7
        ),

        // Golden-hour portrait film.
        RetroCameraModel(
            id: "honeyhour400",
            name: "Honeyhour 400",
            tagline: "Every hour is the last hour of daylight.",
            accent: Color(red: 0.98, green: 0.72, blue: 0.30),
            saturation: 1.05,
            warmth: 0.4,
            tint: 0.05,
            fadeBlacks: 0.08,
            bloomIntensity: 0.3,
            softFocus: 0.6,
            vignetteIntensity: 0.15,
            grainIntensity: 0.15
        ),

        // Cold night / neon.
        RetroCameraModel(
            id: "neonfrost",
            name: "Neonfrost",
            tagline: "Cold streets, loud signs, midnight blue.",
            accent: Color(red: 0.32, green: 0.86, blue: 0.95),
            exposure: -0.1,
            contrast: 1.25,
            saturation: 1.15,
            warmth: -0.4,
            tint: 0.1,
            vignetteIntensity: 0.3,
            grainIntensity: 0.35,
            chromaticAberration: 1.5
        ),

        // Cross-processed slide film.
        RetroCameraModel(
            id: "seafoamslide",
            name: "Seafoam Slide",
            tagline: "Slide film in the wrong soup — greens up, rules out.",
            accent: Color(red: 0.44, green: 0.88, blue: 0.63),
            contrast: 1.15,
            saturation: 1.2,
            tint: -0.3,
            fadeBlacks: 0.1,
            vignetteIntensity: 0.2,
            grainIntensity: 0.2
        ),

        // Homemade pinhole box.
        RetroCameraModel(
            id: "paperpinhole",
            name: "Paper Pinhole",
            tagline: "A shoebox, a needle, and a lot of patience.",
            accent: Color(red: 0.81, green: 0.52, blue: 0.31),
            contrast: 1.1,
            saturation: 0.85,
            warmth: 0.2,
            sepia: 0.2,
            softFocus: 2.2,
            vignetteIntensity: 0.7,
            grainIntensity: 0.4,
            lightLeakIntensity: 0.25
        ),
    ]
}
