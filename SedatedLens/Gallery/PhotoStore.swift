import Combine
import ImageIO
import UIKit

/// Disk-backed photo library. JPEGs live flat in one directory and the whole
/// index is rebuildable from filenames alone:
///
///     <ISO8601-safe timestamp>_<uuid>_<cameraID or "none">.jpg
///
/// Colons are illegal in some file contexts, so the stamp uses `-` throughout;
/// it stays lexicographically sortable and round-trips through the formatter.
final class PhotoStore: ObservableObject {
    static let shared = PhotoStore()

    /// Newest first. Mutated only on the main thread.
    @Published private(set) var photos: [SavedPhoto] = []

    private let directory: URL
    private let fileManager = FileManager.default
    private let ioQueue = DispatchQueue(label: "com.nicksepka.sedatedlens.photostore-io", qos: .userInitiated)
    private let thumbnailCache = NSCache<NSString, UIImage>()

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss-SSS'Z'"
        return f
    }()

    /// - Parameter directory: storage folder; `nil` uses Documents/Photos.
    ///   Injectable so tests can point the store at a temporary directory.
    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = docs.appendingPathComponent("Photos", isDirectory: true)
        }
        thumbnailCache.countLimit = 512
        // Filename-only scan — no image decoding — so running it inline keeps
        // init cheap while guaranteeing `photos` is populated on return.
        photos = Self.scan(directory: self.directory)
    }

    // MARK: - Public API

    @discardableResult
    func save(_ image: UIImage, cameraID: String?) -> SavedPhoto? {
        guard let data = image.jpegData(compressionQuality: 0.92) else { return nil }
        let id = UUID()
        let createdAt = Date()
        let url = directory.appendingPathComponent(
            Self.fileName(id: id, createdAt: createdAt, cameraID: cameraID)
        )

        // Synchronous so the SavedPhoto can be returned; serialized on ioQueue
        // so writes never interleave with deletes.
        var failed = false
        ioQueue.sync {
            do {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch {
                failed = true
            }
        }
        guard !failed else { return nil }

        let photo = SavedPhoto(id: id, url: url, createdAt: createdAt, cameraID: cameraID)
        onMain { $0.photos.insert(photo, at: 0) }
        return photo
    }

    func delete(_ photo: SavedPhoto) {
        onMain { $0.photos.removeAll { $0.id == photo.id } }
        // Synchronous like save(): disk and index agree by the time this returns.
        ioQueue.sync { [fileManager] in
            try? fileManager.removeItem(at: photo.url)
        }
        // Thumbnail cache entries for this photo are keyed by its UUID and can
        // never be requested again; NSCache evicts them under memory pressure.
    }

    func image(for photo: SavedPhoto) -> UIImage? {
        guard let data = try? Data(contentsOf: photo.url) else { return nil }
        return UIImage(data: data)
    }

    /// - Parameter maxDimension: long-edge cap in **pixels** (multiply point
    ///   sizes by the display scale at the call site).
    func thumbnail(for photo: SavedPhoto, maxDimension: CGFloat) -> UIImage? {
        let pixels = max(16, Int(maxDimension.rounded()))
        let key = "\(photo.id.uuidString)#\(pixels)" as NSString
        if let cached = thumbnailCache.object(forKey: key) { return cached }

        guard let source = CGImageSourceCreateWithURL(photo.url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let image = UIImage(cgImage: cgImage)
        thumbnailCache.setObject(image, forKey: key)
        return image
    }

    // MARK: - Index

    private static func scan(directory: URL) -> [SavedPhoto] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var result: [SavedPhoto] = []
        for url in urls where url.pathExtension.lowercased() == "jpg" {
            if let photo = photo(fromFileURL: url) {
                result.append(photo)
            } else {
                // A JPEG dropped in by other means: keep it visible rather
                // than orphaning it, dating it from file metadata.
                let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
                    ?? .distantPast
                result.append(SavedPhoto(id: UUID(), url: url, createdAt: created, cameraID: nil))
            }
        }
        return result.sorted { $0.createdAt > $1.createdAt }
    }

    /// Parses `<stamp>_<uuid>_<cameraID>.jpg`. Camera IDs may themselves
    /// contain underscores, so only the first two separators are structural.
    private static func photo(fromFileURL url: URL) -> SavedPhoto? {
        let base = url.deletingPathExtension().lastPathComponent
        let parts = base.split(separator: "_", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3,
              let createdAt = stampFormatter.date(from: String(parts[0])),
              let id = UUID(uuidString: String(parts[1]))
        else { return nil }
        let camera = String(parts[2])
        return SavedPhoto(
            id: id,
            url: url,
            createdAt: createdAt,
            cameraID: camera == "none" ? nil : camera
        )
    }

    private static func fileName(id: UUID, createdAt: Date, cameraID: String?) -> String {
        let stamp = stampFormatter.string(from: createdAt)
        return "\(stamp)_\(id.uuidString)_\(sanitize(cameraID ?? "none")).jpg"
    }

    /// Camera IDs are expected to be plain slugs, but never trust a string
    /// that ends up in a filename.
    private static func sanitize(_ raw: String) -> String {
        let cleaned = String(raw.map { ch -> Character in
            (ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == ".") ? ch : "-"
        })
        return cleaned.isEmpty ? "none" : cleaned
    }

    // MARK: - Threading

    private func onMain(_ mutate: @escaping (PhotoStore) -> Void) {
        if Thread.isMainThread {
            mutate(self)
        } else {
            DispatchQueue.main.async { mutate(self) }
        }
    }
}
