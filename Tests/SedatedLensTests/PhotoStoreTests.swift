import XCTest
import UIKit
@testable import SedatedLens

final class PhotoStoreTests: XCTestCase {

    private var tempDirectories: [URL] = []

    override func tearDownWithError() throws {
        for directory in tempDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        tempDirectories.removeAll()
        try super.tearDownWithError()
    }

    // MARK: - Tests

    func testSaveAddsPhotoWithCameraID() throws {
        let store = PhotoStore(directory: try makeTempDirectory())
        XCTAssertTrue(store.photos.isEmpty)

        let saved = try XCTUnwrap(store.save(Self.makeImage(), cameraID: "test-cam-01"),
                                  "save should return a SavedPhoto")
        XCTAssertEqual(store.photos.count, 1)
        XCTAssertEqual(store.photos.first?.id, saved.id)
        XCTAssertEqual(saved.cameraID, "test-cam-01")
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.url.path),
                      "save should write an image file to disk")
    }

    func testImageRoundTripsWithinAFewPixels() throws {
        let store = PhotoStore(directory: try makeTempDirectory())
        let original = Self.makeImage(width: 120, height: 84)
        let saved = try XCTUnwrap(store.save(original, cameraID: nil))

        let loaded = try XCTUnwrap(store.image(for: saved), "image(for:) should load the saved photo")
        // Compare pixel dimensions; both sides are scale-1 here but multiply
        // through scale anyway in case the store re-encodes at another scale.
        let originalPixels = CGSize(width: original.size.width * original.scale,
                                    height: original.size.height * original.scale)
        let loadedPixels = CGSize(width: loaded.size.width * loaded.scale,
                                  height: loaded.size.height * loaded.scale)
        XCTAssertEqual(loadedPixels.width, originalPixels.width, accuracy: 3)
        XCTAssertEqual(loadedPixels.height, originalPixels.height, accuracy: 3)
    }

    func testSecondStoreRebuildsSameIndex() throws {
        let directory = try makeTempDirectory()
        let first = PhotoStore(directory: directory)
        let saved = try XCTUnwrap(first.save(Self.makeImage(), cameraID: "index-cam"))

        let second = PhotoStore(directory: directory)
        XCTAssertEqual(second.photos.count, 1, "A new store on the same directory should find the photo")
        let rebuilt = try XCTUnwrap(second.photos.first)
        XCTAssertEqual(rebuilt.id, saved.id)
        XCTAssertEqual(rebuilt.cameraID, "index-cam")
        XCTAssertEqual(rebuilt.url.lastPathComponent, saved.url.lastPathComponent)
        XCTAssertNotNil(second.image(for: rebuilt), "Rebuilt entry should load its image")
    }

    func testDeleteRemovesFileAndEntry() throws {
        let store = PhotoStore(directory: try makeTempDirectory())
        let saved = try XCTUnwrap(store.save(Self.makeImage(), cameraID: "doomed-cam"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.url.path))

        store.delete(saved)

        XCTAssertTrue(store.photos.isEmpty, "delete should remove the index entry")
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.url.path),
                       "delete should remove the file on disk")
    }

    // MARK: - Helpers

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        tempDirectories.append(url)
        return url
    }

    private static func makeImage(width: CGFloat = 120, height: CGFloat = 84) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1 // keep point size == pixel size for round-trip checks
        format.opaque = true
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.75, green: 0.42, blue: 0.18, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.94, green: 0.92, blue: 0.85, alpha: 1).setFill()
            context.fill(CGRect(x: 12, y: 12, width: width / 3, height: height / 3))
        }
    }
}
