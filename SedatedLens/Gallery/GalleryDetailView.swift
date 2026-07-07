import Photos
import SwiftUI
import UIKit

/// Full-screen swipeable pager over the saved photos, with edit / save /
/// share / delete actions on the current page.
struct GalleryDetailView: View {
    let startPhoto: SavedPhoto

    @ObservedObject private var store = PhotoStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var selectedID: UUID
    @State private var loadedImages: [UUID: UIImage] = [:]
    @State private var editingItem: GalleryEditingItem?
    @State private var confirmingDelete = false
    @State private var toast: SLToast?

    init(startPhoto: SavedPhoto) {
        self.startPhoto = startPhoto
        _selectedID = State(initialValue: startPhoto.id)
    }

    private var currentPhoto: SavedPhoto? {
        store.photos.first { $0.id == selectedID } ?? store.photos.first
    }

    var body: some View {
        ZStack {
            SLDesign.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                pager
                actionBar
            }
        }
        .onChange(of: selectedID) { _, _ in pruneLoadedImages() }
        .onChange(of: store.photos) { _, newPhotos in
            // Photo under the pager vanished (deleted): move to a valid page
            // or leave the screen entirely.
            if !newPhotos.contains(where: { $0.id == selectedID }) {
                if let first = newPhotos.first {
                    selectedID = first.id
                } else {
                    dismiss()
                }
            }
        }
        .confirmationDialog(
            "Delete this shot?",
            isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { deleteCurrent() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone.")
        }
        .fullScreenCover(item: $editingItem) { item in
            EditorView(
                original: item.image,
                onSave: { edited in
                    editingItem = nil
                    saveEditedCopy(edited)
                },
                onCancel: { editingItem = nil }
            )
            .preferredColorScheme(.dark)
        }
        .slToast($toast)
    }

    // MARK: - Header

    private var header: some View {
        ZStack {
            if let photo = currentPhoto {
                VStack(spacing: 2) {
                    Text(cameraName(for: photo))
                        .font(SLDesign.panelFont(15))
                        .foregroundStyle(SLDesign.cream)
                    Text(photo.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(SLDesign.stampFont(11))
                        .foregroundStyle(SLDesign.amber)
                }
            }
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(SLDesign.cream)
                        .frame(width: 40, height: 40)
                        .background(SLDesign.surface, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close photo")

                Spacer()

                if let photo = currentPhoto,
                   let index = store.photos.firstIndex(where: { $0.id == photo.id }) {
                    Text("\(index + 1)/\(store.photos.count)")
                        .font(SLDesign.stampFont(12))
                        .foregroundStyle(SLDesign.creamDim)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    // MARK: - Pager

    private var pager: some View {
        TabView(selection: $selectedID) {
            ForEach(store.photos) { photo in
                GalleryFullImageView(
                    photo: photo,
                    image: loadedImages[photo.id],
                    onLoad: { loadedImages[photo.id] = $0 }
                )
                .tag(photo.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
    }

    /// Full-size decodes are big (up to 4096 px on the long edge), so keep
    /// only the pages near the current one in memory.
    private func pruneLoadedImages() {
        guard let index = store.photos.firstIndex(where: { $0.id == selectedID }) else { return }
        let keep = Set(
            store.photos.indices
                .filter { abs($0 - index) <= 2 }
                .map { store.photos[$0].id }
        )
        loadedImages = loadedImages.filter { keep.contains($0.key) }
    }

    // MARK: - Action bar

    private var actionBar: some View {
        HStack(spacing: 0) {
            actionButton("EDIT", icon: "slider.horizontal.3") { beginEdit() }
            actionButton("SAVE", icon: "square.and.arrow.down") { saveToLibrary() }
            shareButton
            actionButton("DELETE", icon: "trash", tint: SLDesign.danger) {
                confirmingDelete = true
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 6)
        .background(SLDesign.surface.ignoresSafeArea(edges: .bottom))
    }

    private func actionButton(
        _ title: String,
        icon: String,
        tint: Color = SLDesign.cream,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            actionLabel(title, icon: icon, tint: tint)
        }
        .buttonStyle(.plain)
    }

    private func actionLabel(_ title: String, icon: String, tint: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
            Text(title)
                .font(SLDesign.stampFont(10))
                .kerning(1)
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var shareButton: some View {
        if let photo = currentPhoto {
            ShareLink(item: photo.url) {
                actionLabel("SHARE", icon: "square.and.arrow.up", tint: SLDesign.cream)
            }
            .buttonStyle(.plain)
        } else {
            actionLabel("SHARE", icon: "square.and.arrow.up", tint: SLDesign.creamDim)
                .opacity(0.4)
        }
    }

    // MARK: - Actions

    private func beginEdit() {
        guard let photo = currentPhoto else { return }
        if let image = loadedImages[photo.id] {
            editingItem = GalleryEditingItem(image: image)
            return
        }
        Task {
            let image = await Task.detached(priority: .userInitiated) {
                PhotoStore.shared.image(for: photo)
            }.value
            if let image {
                loadedImages[photo.id] = image
                editingItem = GalleryEditingItem(image: image)
            } else {
                toast = SLToast(text: "Couldn't load photo", isError: true)
            }
        }
    }

    private func saveEditedCopy(_ edited: UIImage) {
        Task {
            let saved = await Task.detached(priority: .userInitiated) {
                PhotoStore.shared.save(edited, cameraID: "edited")
            }.value
            toast = saved != nil
                ? SLToast(text: "Saved as a new shot")
                : SLToast(text: "Save failed", isError: true)
        }
    }

    private func saveToLibrary() {
        guard let photo = currentPhoto else { return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    toast = SLToast(text: "Photo library access denied", isError: true)
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                // Uses the on-disk JPEG directly; no re-encode needed.
                _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: photo.url)
            }) { success, _ in
                DispatchQueue.main.async {
                    toast = success
                        ? SLToast(text: "Saved to your library")
                        : SLToast(text: "Save failed", isError: true)
                }
            }
        }
    }

    private func deleteCurrent() {
        guard let photo = currentPhoto else { return }
        let remaining = store.photos.filter { $0.id != photo.id }
        if remaining.isEmpty {
            store.delete(photo)
            dismiss()
            return
        }
        // Land on the neighbor before the array mutates so the pager never
        // holds an invalid selection.
        let index = store.photos.firstIndex(where: { $0.id == photo.id }) ?? 0
        selectedID = remaining[min(index, remaining.count - 1)].id
        loadedImages.removeValue(forKey: photo.id)
        store.delete(photo)
    }

    // MARK: - Captions

    private func cameraName(for photo: SavedPhoto) -> String {
        guard let cameraID = photo.cameraID else { return "Imported" }
        if cameraID == "edited" { return "Edited" }
        return RetroCameraModel.all.first { $0.id == cameraID }?.name ?? "Imported"
    }
}

// MARK: - Single page

private struct GalleryFullImageView: View {
    let photo: SavedPhoto
    let image: UIImage?
    let onLoad: (UIImage) -> Void

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
                    .tint(SLDesign.creamDim)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: photo.id) {
            guard image == nil else { return }
            let photo = photo
            let full = await Task.detached(priority: .userInitiated) {
                PhotoStore.shared.image(for: photo)
            }.value
            if let full { onLoad(full) }
        }
    }
}
