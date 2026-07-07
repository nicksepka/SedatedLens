import XCTest
@testable import SedatedLens

final class EditAdjustmentsTests: XCTestCase {

    func testNeutralIsNeutral() {
        XCTAssertTrue(EditAdjustments.neutral.isNeutral)
        XCTAssertTrue(EditAdjustments().isNeutral, "Default-initialized adjustments should be neutral")
    }

    func testMutatingAnySingleFieldBreaksNeutrality() {
        let mutations: [(field: String, mutate: (inout EditAdjustments) -> Void)] = [
            ("exposure", { $0.exposure = 0.5 }),
            ("contrast", { $0.contrast = -0.3 }),
            ("saturation", { $0.saturation = 0.4 }),
            ("warmth", { $0.warmth = 0.2 }),
            ("tint", { $0.tint = -0.6 }),
            ("highlights", { $0.highlights = 0.7 }),
            ("shadows", { $0.shadows = -0.45 }),
            ("sharpness", { $0.sharpness = 0.3 }),
            ("vignette", { $0.vignette = 0.8 }),
            ("grain", { $0.grain = 0.25 }),
        ]

        for entry in mutations {
            var adjustments = EditAdjustments.neutral
            entry.mutate(&adjustments)
            XCTAssertFalse(adjustments.isNeutral,
                           "Changing \(entry.field) alone should make isNeutral false")
        }
    }

    func testRevertingAMutationRestoresNeutrality() {
        var adjustments = EditAdjustments.neutral
        adjustments.exposure = 0.5
        XCTAssertFalse(adjustments.isNeutral)
        adjustments.exposure = 0
        XCTAssertTrue(adjustments.isNeutral, "Restoring the default value should restore neutrality")
    }
}
