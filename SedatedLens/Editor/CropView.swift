import SwiftUI
import UIKit

// MARK: - Aspect presets

enum CropAspect: String, CaseIterable, Identifiable {
    case free = "Free"
    case square = "1:1"
    case fourThree = "4:3"
    case threeFour = "3:4"
    case wide = "16:9"
    case tall = "9:16"

    var id: String { rawValue }

    /// width / height in screen space; nil = unconstrained.
    var ratio: CGFloat? {
        switch self {
        case .free: return nil
        case .square: return 1
        case .fourThree: return 4.0 / 3.0
        case .threeFour: return 3.0 / 4.0
        case .wide: return 16.0 / 9.0
        case .tall: return 9.0 / 16.0
        }
    }
}

// MARK: - Crop editor

/// Full-height crop/rotate/flip editor shown while the CROP tool is active.
/// Works on local state; only Apply writes back into the recipe.
struct CropEditorView: View {
    @ObservedObject var viewModel: EditorViewModel
    let onApply: (GeometryEdit) -> Void
    let onCancel: () -> Void

    @State private var displayImage: UIImage?
    @State private var quarterTurns = 0
    @State private var flipped = false
    /// Normalized (0...1) crop in displayed-image space, top-left origin.
    @State private var normalizedRect = GeometryEdit.fullCrop
    @State private var aspect: CropAspect = .free

    private enum Handle: Equatable {
        case move
        case corner(right: Bool, bottom: Bool)
    }
    @State private var activeHandle: Handle?
    @State private var dragStartRect: CGRect = .zero

    private static let minSide: CGFloat = 44

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack {
                    if let image = displayImage {
                        let frame = Self.fittedRect(imageSize: image.size, in: geo.size)
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: frame.width, height: frame.height)
                            .position(x: frame.midX, y: frame.midY)
                        cropOverlay(imageFrame: frame)
                    } else {
                        ProgressView().tint(SLDesign.creamDim)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(14)

            controls
        }
        .onAppear {
            let g = viewModel.recipe.geometry
            quarterTurns = g.quarterTurns
            flipped = g.flippedHorizontally
            normalizedRect = g.cropRect
            reloadPreview()
        }
    }

    // MARK: Overlay drawing + gestures

    private func cropOverlay(imageFrame: CGRect) -> some View {
        let rect = viewRect(in: imageFrame)
        return ZStack {
            // Dim everything outside the crop.
            Path { path in
                path.addRect(imageFrame)
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))

            // Border + thirds grid.
            Path { path in
                path.addRect(rect)
                for i in 1...2 {
                    let x = rect.minX + rect.width * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: rect.minY))
                    path.addLine(to: CGPoint(x: x, y: rect.maxY))
                    let y = rect.minY + rect.height * CGFloat(i) / 3
                    path.move(to: CGPoint(x: rect.minX, y: y))
                    path.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
            }
            .stroke(SLDesign.cream.opacity(0.7), lineWidth: 1)

            ForEach(0..<4, id: \.self) { i in
                let right = i % 2 == 1
                let bottom = i >= 2
                Circle()
                    .fill(SLDesign.cream)
                    .overlay(Circle().stroke(SLDesign.bg, lineWidth: 2))
                    .frame(width: 16, height: 16)
                    .position(
                        x: right ? rect.maxX : rect.minX,
                        y: bottom ? rect.maxY : rect.minY
                    )
            }
        }
        .contentShape(Rectangle())
        .gesture(dragGesture(imageFrame: imageFrame))
    }

    private func dragGesture(imageFrame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let rect = viewRect(in: imageFrame)
                if activeHandle == nil {
                    activeHandle = Self.hitTest(point: value.startLocation, rect: rect)
                    dragStartRect = rect
                }
                guard let handle = activeHandle else { return }
                var updated = rect
                switch handle {
                case .move:
                    var moved = dragStartRect.offsetBy(dx: value.translation.width, dy: value.translation.height)
                    moved.origin.x = min(max(moved.origin.x, imageFrame.minX), imageFrame.maxX - moved.width)
                    moved.origin.y = min(max(moved.origin.y, imageFrame.minY), imageFrame.maxY - moved.height)
                    updated = moved
                case .corner(let right, let bottom):
                    updated = Self.resize(
                        startRect: dragStartRect,
                        cornerRight: right,
                        cornerBottom: bottom,
                        to: value.location,
                        within: imageFrame,
                        ratio: aspect.ratio
                    )
                }
                setNormalized(from: updated, imageFrame: imageFrame)
            }
            .onEnded { _ in
                activeHandle = nil
            }
    }

    private static func hitTest(point: CGPoint, rect: CGRect) -> Handle? {
        let grab: CGFloat = 34
        for (right, bottom) in [(false, false), (true, false), (false, true), (true, true)] {
            let corner = CGPoint(x: right ? rect.maxX : rect.minX, y: bottom ? rect.maxY : rect.minY)
            if abs(point.x - corner.x) <= grab, abs(point.y - corner.y) <= grab {
                return .corner(right: right, bottom: bottom)
            }
        }
        return rect.insetBy(dx: -8, dy: -8).contains(point) ? .move : nil
    }

    /// Resize with the opposite corner anchored; keeps ratio when locked and
    /// stays inside the image frame.
    private static func resize(startRect: CGRect, cornerRight: Bool, cornerBottom: Bool, to location: CGPoint, within bounds: CGRect, ratio: CGFloat?) -> CGRect {
        let anchor = CGPoint(
            x: cornerRight ? startRect.minX : startRect.maxX,
            y: cornerBottom ? startRect.minY : startRect.maxY
        )
        let px = min(max(location.x, bounds.minX), bounds.maxX)
        let py = min(max(location.y, bounds.minY), bounds.maxY)
        var width = max(abs(px - anchor.x), minSide)
        var height = max(abs(py - anchor.y), minSide)

        let maxWidth = cornerRight ? bounds.maxX - anchor.x : anchor.x - bounds.minX
        let maxHeight = cornerBottom ? bounds.maxY - anchor.y : anchor.y - bounds.minY

        if let ratio {
            // Follow the pointer's dominant axis, then clamp preserving ratio.
            if width / ratio >= height { height = width / ratio } else { width = height * ratio }
            if width > maxWidth {
                width = maxWidth
                height = width / ratio
            }
            if height > maxHeight {
                height = maxHeight
                width = height * ratio
            }
        } else {
            width = min(width, maxWidth)
            height = min(height, maxHeight)
        }
        width = max(width, 8)
        height = max(height, 8)

        return CGRect(
            x: cornerRight ? anchor.x : anchor.x - width,
            y: cornerBottom ? anchor.y : anchor.y - height,
            width: width,
            height: height
        )
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CropAspect.allCases) { preset in
                        aspectChip(preset)
                    }
                }
                .padding(.horizontal, 16)
            }

            HStack(spacing: 24) {
                Button(action: rotateClockwise) {
                    Label("Rotate", systemImage: "rotate.right")
                        .font(SLDesign.panelFont(12))
                }
                Button(action: flipHorizontal) {
                    Label("Flip", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                        .font(SLDesign.panelFont(12))
                }
            }
            .foregroundStyle(SLDesign.cream)
            .buttonStyle(.plain)

            HStack {
                Button {
                    onCancel()
                } label: {
                    Text("Cancel")
                        .font(SLDesign.panelFont(13))
                        .foregroundStyle(SLDesign.creamDim)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(SLDesign.surfaceHi))
                }
                Spacer()
                Button {
                    var g = GeometryEdit()
                    g.quarterTurns = quarterTurns
                    g.flippedHorizontally = flipped
                    g.cropRect = normalizedRect
                    onApply(g)
                } label: {
                    Text("Apply")
                        .font(SLDesign.panelFont(13))
                        .foregroundStyle(SLDesign.bg)
                        .padding(.horizontal, 26)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(SLDesign.amber))
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 12)
    }

    private func aspectChip(_ preset: CropAspect) -> some View {
        let selected = aspect == preset
        return Button {
            aspect = preset
            if let ratio = preset.ratio {
                applyAspectPreset(ratio)
            }
        } label: {
            Text(preset.rawValue)
                .font(SLDesign.panelFont(11))
                .foregroundStyle(selected ? SLDesign.bg : SLDesign.cream)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(Capsule().fill(selected ? SLDesign.amber : SLDesign.surfaceHi))
        }
        .buttonStyle(.plain)
    }

    // MARK: State transforms

    private func rotateClockwise() {
        // Displayed space always rotates clockwise; when mirrored, the
        // underlying (rotate-then-flip) decomposition needs the inverse turn.
        quarterTurns = (((quarterTurns + (flipped ? -1 : 1)) % 4) + 4) % 4
        let r = normalizedRect
        normalizedRect = CGRect(x: 1 - r.maxY, y: r.minX, width: r.height, height: r.width)
        reloadPreview()
    }

    private func flipHorizontal() {
        flipped.toggle()
        let r = normalizedRect
        normalizedRect = CGRect(x: 1 - r.maxX, y: r.minY, width: r.width, height: r.height)
        reloadPreview()
    }

    private func applyAspectPreset(_ ratio: CGFloat) {
        guard let image = displayImage, image.size.width > 0, image.size.height > 0 else { return }
        // Largest centered rect with the requested screen-space ratio.
        let imageRatio = image.size.width / image.size.height
        var w: CGFloat = 1
        var h: CGFloat = 1
        if ratio > imageRatio {
            h = imageRatio / ratio
        } else {
            w = ratio / imageRatio
        }
        normalizedRect = CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
    }

    private func reloadPreview() {
        viewModel.geometryPreview(quarterTurns: quarterTurns, flipped: flipped) { image in
            displayImage = image
        }
    }

    // MARK: Coordinate mapping

    private static func fittedRect(imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (container.width - size.width) / 2,
            y: (container.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    private func viewRect(in imageFrame: CGRect) -> CGRect {
        CGRect(
            x: imageFrame.minX + normalizedRect.minX * imageFrame.width,
            y: imageFrame.minY + normalizedRect.minY * imageFrame.height,
            width: normalizedRect.width * imageFrame.width,
            height: normalizedRect.height * imageFrame.height
        )
    }

    private func setNormalized(from rect: CGRect, imageFrame: CGRect) {
        guard imageFrame.width > 0, imageFrame.height > 0 else { return }
        let clipped = rect.intersection(imageFrame)
        guard !clipped.isEmpty else { return }
        normalizedRect = CGRect(
            x: (clipped.minX - imageFrame.minX) / imageFrame.width,
            y: (clipped.minY - imageFrame.minY) / imageFrame.height,
            width: clipped.width / imageFrame.width,
            height: clipped.height / imageFrame.height
        )
    }
}
