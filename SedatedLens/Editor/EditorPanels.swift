import SwiftUI
import UIKit

// MARK: - Adjust

struct AdjustPanel: View {
    @ObservedObject var viewModel: EditorViewModel

    private struct Row: Identifiable {
        let id: String
        let icon: String
        let keyPath: WritableKeyPath<EditAdjustments, Double>
        let range: ClosedRange<Double>
    }

    private static let rows: [Row] = [
        Row(id: "Exposure", icon: "sun.max", keyPath: \.exposure, range: -1...1),
        Row(id: "Contrast", icon: "circle.lefthalf.filled", keyPath: \.contrast, range: -1...1),
        Row(id: "Saturation", icon: "paintpalette", keyPath: \.saturation, range: -1...1),
        Row(id: "Warmth", icon: "thermometer.medium", keyPath: \.warmth, range: -1...1),
        Row(id: "Tint", icon: "camera.filters", keyPath: \.tint, range: -1...1),
        Row(id: "Highlights", icon: "sun.min", keyPath: \.highlights, range: -1...1),
        Row(id: "Shadows", icon: "moon", keyPath: \.shadows, range: -1...1),
        Row(id: "Sharpness", icon: "wand.and.rays", keyPath: \.sharpness, range: 0...1),
        Row(id: "Vignette", icon: "smallcircle.filled.circle", keyPath: \.vignette, range: 0...1),
        Row(id: "Grain", icon: "circle.dotted", keyPath: \.grain, range: 0...1),
    ]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 4) {
                ForEach(Self.rows) { row in
                    sliderRow(row)
                }
                Button {
                    viewModel.resetAllAdjustments()
                } label: {
                    Text("Reset All")
                        .font(SLDesign.panelFont(12))
                        .foregroundStyle(resetEnabled ? SLDesign.danger : SLDesign.creamDim)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(SLDesign.surfaceHi))
                }
                .buttonStyle(.plain)
                .disabled(!resetEnabled)
                .padding(.top, 8)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private var resetEnabled: Bool { !viewModel.recipe.adjustments.isNeutral }

    private func sliderRow(_ row: Row) -> some View {
        let value = viewModel.recipe.adjustments[keyPath: row.keyPath]
        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: row.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 18)
                Text(row.id)
                    .font(SLDesign.panelFont(12, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(abs(value) > 0.001 ? SLDesign.cream : SLDesign.creamDim)
            .frame(width: 108, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                // Double-tap the label to zero this adjustment.
                viewModel.resetAdjustment(row.keyPath)
            }

            Slider(
                value: viewModel.adjustmentBinding(row.keyPath),
                in: row.range,
                onEditingChanged: { editing in
                    if editing {
                        viewModel.beginTransaction()
                    } else {
                        viewModel.endTransaction()
                    }
                }
            )
            .tint(SLDesign.amber)

            Text(formatted(value))
                .font(SLDesign.stampFont(10))
                .foregroundStyle(abs(value) > 0.001 ? SLDesign.amber : SLDesign.creamDim)
                .frame(width: 42, alignment: .trailing)
        }
        .frame(height: 34)
    }

    private func formatted(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if abs(rounded) < 0.005 { return "0" }
        return String(format: "%+.2f", rounded)
    }
}

// MARK: - Looks

struct LooksPanel: View {
    @ObservedObject var viewModel: EditorViewModel

    var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    noneThumb
                    ForEach(RetroCameraModel.all) { camera in
                        lookThumb(camera)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            .frame(height: 112)

            if viewModel.recipe.lookCameraID != nil {
                HStack(spacing: 10) {
                    Text("STRENGTH")
                        .font(SLDesign.panelFont(10))
                        .foregroundStyle(SLDesign.creamDim)
                    Slider(
                        value: viewModel.lookStrengthBinding,
                        in: 0...1,
                        onEditingChanged: { editing in
                            if editing {
                                viewModel.beginTransaction()
                            } else {
                                viewModel.endTransaction()
                            }
                        }
                    )
                    .tint(SLDesign.amber)
                    Text("\(Int((viewModel.recipe.lookStrength * 100).rounded()))%")
                        .font(SLDesign.stampFont(11))
                        .foregroundStyle(SLDesign.amber)
                        .frame(width: 44, alignment: .trailing)
                }
                .padding(.horizontal, 16)
            } else {
                Text("Pick a camera look, then blend it to taste.")
                    .font(SLDesign.panelFont(11, weight: .medium))
                    .foregroundStyle(SLDesign.creamDim)
            }
        }
        .padding(.vertical, 10)
        .onAppear { viewModel.prepareLookThumbnails() }
    }

    private var noneThumb: some View {
        thumbCell(
            title: "None",
            image: viewModel.noneLookThumbnail,
            selected: viewModel.recipe.lookCameraID == nil,
            accent: SLDesign.cream
        ) {
            viewModel.selectLook(nil)
        }
    }

    private func lookThumb(_ camera: RetroCameraModel) -> some View {
        thumbCell(
            title: camera.name,
            image: viewModel.lookThumbnails[camera.id],
            selected: viewModel.recipe.lookCameraID == camera.id,
            accent: camera.accent
        ) {
            viewModel.selectLook(camera.id)
        }
    }

    private func thumbCell(title: String, image: UIImage?, selected: Bool, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(SLDesign.surfaceHi)
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 68, height: 68)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    } else {
                        ProgressView()
                            .tint(SLDesign.creamDim)
                    }
                }
                .frame(width: 68, height: 68)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(selected ? SLDesign.amber : Color.white.opacity(0.08), lineWidth: selected ? 2 : 1)
                )

                Text(title)
                    .font(SLDesign.panelFont(9))
                    .foregroundStyle(selected ? accent : SLDesign.creamDim)
                    .lineLimit(1)
                    .frame(width: 70)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Stamp / frame

struct StampPanel: View {
    @ObservedObject var viewModel: EditorViewModel

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM dd ''yy"
        return f
    }()

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("DATE STAMP")
                        .font(SLDesign.panelFont(12))
                        .foregroundStyle(SLDesign.cream)
                    Text(Self.stampFormatter.string(from: viewModel.stampDate))
                        .font(SLDesign.stampFont(15))
                        .foregroundStyle(viewModel.recipe.dateStampOn ? SLDesign.amber : SLDesign.creamDim)
                        .shadow(color: viewModel.recipe.dateStampOn ? SLDesign.amber.opacity(0.6) : .clear, radius: 4)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { viewModel.recipe.dateStampOn },
                    set: { viewModel.setDateStamp($0) }
                ))
                .labelsHidden()
                .tint(SLDesign.amber)
            }
            .padding(.horizontal, 18)

            VStack(alignment: .leading, spacing: 8) {
                Text("FRAME")
                    .font(SLDesign.panelFont(12))
                    .foregroundStyle(SLDesign.cream)
                    .padding(.horizontal, 18)
                HStack(spacing: 12) {
                    frameOption(.none, title: "None")
                    frameOption(.instantWhite, title: "Instant")
                    frameOption(.filmBlack, title: "Film")
                }
                .padding(.horizontal, 18)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
    }

    private func frameOption(_ style: FrameStyle, title: String) -> some View {
        let selected = viewModel.recipe.frame == style
        return Button {
            viewModel.setFrame(style)
        } label: {
            VStack(spacing: 6) {
                framePreview(style)
                    .frame(width: 56, height: 56)
                Text(title)
                    .font(SLDesign.panelFont(10))
                    .foregroundStyle(selected ? SLDesign.amber : SLDesign.creamDim)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? SLDesign.surfaceHi : SLDesign.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(selected ? SLDesign.amber.opacity(0.6) : .clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    /// Tiny procedural mock of each frame style; the real border is composited
    /// by FilterEngine at render time.
    @ViewBuilder
    private func framePreview(_ style: FrameStyle) -> some View {
        let photo = LinearGradient(
            colors: [SLDesign.amber.opacity(0.5), Color(red: 0.25, green: 0.35, blue: 0.5)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        switch style {
        case .none:
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(photo)
        case .instantWhite:
            VStack(spacing: 0) {
                Rectangle().fill(photo)
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
                Rectangle().fill(Color.clear).frame(height: 13)
            }
            .background(RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.92)))
        case .filmBlack:
            RoundedRectangle(cornerRadius: 2)
                .fill(photo)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.black))
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(Color.white.opacity(0.15), lineWidth: 0.5)
                )
        }
    }
}
