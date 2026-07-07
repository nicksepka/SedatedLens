import SwiftUI
import UIKit

/// The camera IS the home screen. RootView hosts the full-screen viewfinder,
/// adds a single gallery-entry chip in the bottom-right corner, and presents
/// the gallery. CameraView owns every other on-screen control.
struct RootView: View {
    @ObservedObject private var store = PhotoStore.shared
    @Environment(\.displayScale) private var displayScale
    @State private var showGallery = false

    var body: some View {
        ZStack {
            SLDesign.bg.ignoresSafeArea()

            CameraView { image, camera in
                PhotoStore.shared.save(image, cameraID: camera.id)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            galleryChip
                .padding(.trailing, 16)
                .padding(.bottom, 28)
        }
        .fullScreenCover(isPresented: $showGallery) {
            GalleryView()
                .preferredColorScheme(.dark)
        }
    }

    private var galleryChip: some View {
        Button {
            showGallery = true
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(SLDesign.surface)
                if let latest = store.photos.first {
                    GalleryThumbnailView(photo: latest, maxPixelSize: 56 * displayScale)
                        // New capture -> new photo id -> rebuild so the chip refreshes.
                        .id(latest.id)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(SLDesign.creamDim)
                }
            }
            .frame(width: 52, height: 52)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(SLDesign.cream.opacity(0.25), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open gallery")
    }
}
