import SwiftUI
import UIKit

/// Full-screen non-destructive photo editor.
/// Pipeline: crop/rotate/flip -> look -> adjustments -> retouch -> stamp/frame.
struct EditorView: View {
    @StateObject private var viewModel: EditorViewModel
    private let onSave: (UIImage) -> Void
    private let onCancel: () -> Void

    init(original: UIImage, onSave: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: EditorViewModel(original: original))
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            if viewModel.activeTool == .crop, viewModel.isReady {
                CropEditorView(
                    viewModel: viewModel,
                    onApply: { geometry in
                        viewModel.applyGeometry(geometry)
                        viewModel.activeTool = .adjust
                    },
                    onCancel: { viewModel.activeTool = .adjust }
                )
            } else {
                previewArea
                panelArea
                    .frame(height: 216)
                    .frame(maxWidth: .infinity)
                    .background(SLDesign.surface)
            }

            toolTabBar
        }
        .background(SLDesign.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .overlay { savingOverlay }
        .alert("Couldn't Save", isPresented: $viewModel.saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The edited photo couldn't be rendered. Try again.")
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 18) {
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SLDesign.cream)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(SLDesign.surfaceHi))
            }
            .buttonStyle(.plain)

            Spacer()

            Button(action: viewModel.undo) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(viewModel.canUndo ? SLDesign.cream : SLDesign.creamDim.opacity(0.4))
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.canUndo)

            Button(action: viewModel.redo) {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(viewModel.canRedo ? SLDesign.cream : SLDesign.creamDim.opacity(0.4))
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.canRedo)

            // Press and hold to compare against the untouched photo.
            Image(systemName: viewModel.isComparing ? "square.filled.on.square" : "square.on.square")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(viewModel.isReady ? SLDesign.cream : SLDesign.creamDim.opacity(0.4))
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in if viewModel.isReady { viewModel.isComparing = true } }
                        .onEnded { _ in viewModel.isComparing = false }
                )

            Spacer()

            Button {
                viewModel.performSave { image in
                    if let image { onSave(image) }
                }
            } label: {
                Text("Save")
                    .font(SLDesign.panelFont(14))
                    .foregroundStyle(saveEnabled ? SLDesign.bg : SLDesign.creamDim)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(saveEnabled ? SLDesign.amber : SLDesign.surfaceHi))
            }
            .buttonStyle(.plain)
            .disabled(!saveEnabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var saveEnabled: Bool { viewModel.isReady && !viewModel.isSaving }

    // MARK: Preview

    private var previewArea: some View {
        ZStack {
            if viewModel.loadFailed {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 28))
                    Text("This photo couldn't be loaded.")
                        .font(SLDesign.panelFont(13, weight: .medium))
                }
                .foregroundStyle(SLDesign.creamDim)
            } else if let image = displayedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        if viewModel.activeTool == .retouch, !viewModel.isComparing {
                            RetouchCanvasView(viewModel: viewModel)
                        }
                    }
                    .overlay(alignment: .top) {
                        if viewModel.isComparing {
                            Text("ORIGINAL")
                                .font(SLDesign.panelFont(10))
                                .foregroundStyle(SLDesign.bg)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(SLDesign.amber))
                                .padding(.top, 8)
                        }
                    }
            } else {
                ProgressView().tint(SLDesign.creamDim)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(12)
    }

    private var displayedImage: UIImage? {
        if viewModel.isComparing { return viewModel.basePreview ?? viewModel.previewImage }
        return viewModel.previewImage ?? viewModel.basePreview
    }

    // MARK: Panels

    @ViewBuilder
    private var panelArea: some View {
        switch viewModel.activeTool {
        case .adjust:
            AdjustPanel(viewModel: viewModel)
        case .looks:
            LooksPanel(viewModel: viewModel)
        case .retouch:
            RetouchPanel(viewModel: viewModel)
        case .stamp:
            StampPanel(viewModel: viewModel)
        case .crop:
            // Crop replaces the whole preview + panel area.
            EmptyView()
        }
    }

    // MARK: Tool tabs

    private var toolTabBar: some View {
        HStack(spacing: 0) {
            ForEach(EditorTool.allCases) { tool in
                let selected = viewModel.activeTool == tool
                Button {
                    viewModel.activeTool = tool
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tool.icon)
                            .font(.system(size: 17, weight: .semibold))
                        Text(tool.title)
                            .font(SLDesign.panelFont(9))
                    }
                    .foregroundStyle(selected ? SLDesign.amber : SLDesign.creamDim)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.isReady && tool != .adjust)
            }
        }
        .background(SLDesign.bg)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 1)
        }
    }

    // MARK: Saving overlay

    @ViewBuilder
    private var savingOverlay: some View {
        if viewModel.isSaving {
            ZStack {
                Color.black.opacity(0.55).ignoresSafeArea()
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(SLDesign.amber)
                    Text("Rendering full resolution…")
                        .font(SLDesign.panelFont(12, weight: .medium))
                        .foregroundStyle(SLDesign.cream)
                }
                .padding(24)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(SLDesign.surface)
                )
            }
            .transition(.opacity)
        }
    }
}
