import SwiftUI
import UIKit

// MARK: - Toast

/// Lightweight transient status message. A fresh `id` per instance means
/// showing the same text twice still re-triggers the auto-dismiss timer.
struct SLToast: Equatable {
    let id = UUID()
    let text: String
    let isError: Bool

    init(text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

private struct SLToastModifier: ViewModifier {
    @Binding var toast: SLToast?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                ZStack {
                    if let toast {
                        HStack(spacing: 8) {
                            Image(systemName: toast.isError
                                  ? "exclamationmark.triangle.fill"
                                  : "checkmark.circle.fill")
                                .foregroundStyle(toast.isError ? SLDesign.danger : SLDesign.amber)
                            Text(toast.text)
                                .font(SLDesign.panelFont(14))
                                .foregroundStyle(SLDesign.cream)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(SLDesign.surfaceHi, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08)))
                        .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 90) // clears bottom action bars
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: toast?.id)
            }
            .task(id: toast?.id) {
                guard toast != nil else { return }
                try? await Task.sleep(nanoseconds: 2_400_000_000)
                if !Task.isCancelled { toast = nil }
            }
    }
}

extension View {
    func slToast(_ toast: Binding<SLToast?>) -> some View {
        modifier(SLToastModifier(toast: toast))
    }
}

// MARK: - Async thumbnail cell

/// Fills whatever frame its parent proposes with a center-cropped thumbnail,
/// loading the JPEG off the main thread via PhotoStore's cached decoder.
struct GalleryThumbnailView: View {
    let photo: SavedPhoto
    /// In pixels — multiply point sizes by displayScale at the call site.
    let maxPixelSize: CGFloat

    @State private var image: UIImage?

    var body: some View {
        SLDesign.surface
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: photo.id) {
                guard image == nil else { return }
                let photo = photo
                let size = maxPixelSize
                image = await Task.detached(priority: .userInitiated) {
                    PhotoStore.shared.thumbnail(for: photo, maxDimension: size)
                }.value
            }
    }
}

// MARK: - Editor presentation

/// Identifiable wrapper so a UIImage can drive `fullScreenCover(item:)`.
struct GalleryEditingItem: Identifiable {
    let id = UUID()
    let image: UIImage
}

// MARK: - Image normalization

extension UIImage {
    /// Redraws the image with its orientation baked in (`.up`, scale 1),
    /// optionally capping the long edge in pixels. Returns `self` untouched
    /// when nothing needs to change.
    func slNormalized(maxLongEdge: CGFloat? = nil) -> UIImage {
        let pixelW = size.width * scale
        let pixelH = size.height * scale
        guard pixelW > 0, pixelH > 0 else { return self }

        var targetW = pixelW
        var targetH = pixelH
        if let maxLongEdge, max(pixelW, pixelH) > maxLongEdge {
            let k = maxLongEdge / max(pixelW, pixelH)
            targetW = (pixelW * k).rounded()
            targetH = (pixelH * k).rounded()
        }

        let needsResize = targetW != pixelW || targetH != pixelH
        if imageOrientation == .up, !needsResize, scale == 1 { return self }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true // output is JPEG; avoids an alpha channel
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: targetW, height: targetH),
            format: format
        )
        return renderer.image { _ in
            draw(in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        }
    }
}
