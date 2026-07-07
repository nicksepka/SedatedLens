import PhotosUI
import SwiftUI
import UIKit

/// Grid of every saved shot, newest first, plus photo-library import.
/// Presented full-screen from RootView.
struct GalleryView: View {
    private enum ImportMode {
        case editSingle // pick one, save it, jump straight into the editor
        case batch      // pick up to 20, just add them to the store
    }

    @ObservedObject private var store = PhotoStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    @State private var importMode: ImportMode = .editSingle
    @State private var pickerPresented = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var isImporting = false
    @State private var selectedPhoto: SavedPhoto?
    @State private var editingItem: GalleryEditingItem?
    @State private var toast: SLToast?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        NavigationStack {
            Group {
                if store.photos.isEmpty {
                    emptyState
                } else {
                    grid
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SLDesign.bg.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .toolbarBackground(SLDesign.bg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .photosPicker(
            isPresented: $pickerPresented,
            selection: $pickerItems,
            maxSelectionCount: importMode == .editSingle ? 1 : 20,
            matching: .images
        )
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            pickerItems = []
            handleImport(items)
        }
        .fullScreenCover(item: $selectedPhoto) { photo in
            GalleryDetailView(startPhoto: photo)
                .preferredColorScheme(.dark)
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
        .overlay { importingOverlay }
        .slToast($toast)
    }

    // MARK: - Pieces

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(store.photos) { photo in
                    Button {
                        selectedPhoto = photo
                    } label: {
                        GalleryThumbnailView(photo: photo, maxPixelSize: 160 * displayScale)
                            .aspectRatio(1, contentMode: .fit)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photo")
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(SLDesign.creamDim, style: StrokeStyle(lineWidth: 2, dash: [8, 7]))
                .frame(width: 148, height: 148)
                .overlay {
                    // Simple lens doodle: two concentric circles + a glint.
                    ZStack {
                        Circle()
                            .strokeBorder(SLDesign.creamDim, lineWidth: 2)
                            .frame(width: 64, height: 64)
                        Circle()
                            .strokeBorder(SLDesign.creamDim.opacity(0.7), lineWidth: 2)
                            .frame(width: 34, height: 34)
                        Circle()
                            .fill(SLDesign.creamDim)
                            .frame(width: 6, height: 6)
                            .offset(x: 10, y: -10)
                    }
                }
            Text("No shots yet")
                .font(SLDesign.panelFont(18))
                .foregroundStyle(SLDesign.cream)
            Text("Shoot with a retro cam, or import\nfrom your photo library.")
                .font(SLDesign.panelFont(13, weight: .regular))
                .foregroundStyle(SLDesign.creamDim)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SLDesign.cream)
            }
            .accessibilityLabel("Close gallery")
        }
        ToolbarItem(placement: .principal) {
            Text("SHOTS")
                .font(SLDesign.stampFont(15))
                .kerning(3)
                .foregroundStyle(SLDesign.amber)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    importMode = .editSingle
                    pickerPresented = true
                } label: {
                    Label("Import & Edit", systemImage: "slider.horizontal.3")
                }
                Button {
                    importMode = .batch
                    pickerPresented = true
                } label: {
                    Label("Import up to 20", systemImage: "square.stack.3d.down.right")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(SLDesign.amber)
            }
            .accessibilityLabel("Import photos")
        }
    }

    @ViewBuilder
    private var importingOverlay: some View {
        if isImporting {
            ZStack {
                Color.black.opacity(0.5).ignoresSafeArea()
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(SLDesign.amber)
                    Text("Importing…")
                        .font(SLDesign.panelFont(14))
                        .foregroundStyle(SLDesign.cream)
                }
                .padding(24)
                .background(SLDesign.surfaceHi, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    // MARK: - Import

    private func handleImport(_ items: [PhotosPickerItem]) {
        let mode = importMode
        isImporting = true
        Task {
            var loaded: [UIImage] = []
            var failures = 0
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let raw = UIImage(data: data) {
                    let normalized = await Task.detached(priority: .userInitiated) {
                        raw.slNormalized(maxLongEdge: 4096)
                    }.value
                    loaded.append(normalized)
                } else {
                    failures += 1
                }
            }

            switch mode {
            case .editSingle:
                if let image = loaded.first {
                    let saved = await Task.detached(priority: .userInitiated) {
                        PhotoStore.shared.save(image, cameraID: nil)
                    }.value
                    if saved != nil {
                        editingItem = GalleryEditingItem(image: image)
                    } else {
                        toast = SLToast(text: "Import failed", isError: true)
                    }
                } else {
                    toast = SLToast(text: "Couldn't load that photo", isError: true)
                }

            case .batch:
                var savedCount = 0
                for image in loaded {
                    let saved = await Task.detached(priority: .userInitiated) {
                        PhotoStore.shared.save(image, cameraID: nil)
                    }.value
                    if saved != nil { savedCount += 1 } else { failures += 1 }
                }
                if savedCount > 0 {
                    let suffix = failures > 0 ? " (\(failures) failed)" : ""
                    toast = SLToast(
                        text: "Imported \(savedCount) photo\(savedCount == 1 ? "" : "s")\(suffix)"
                    )
                } else {
                    toast = SLToast(text: "Import failed", isError: true)
                }
            }
            isImporting = false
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
}
