import SwiftUI
import CoreGraphics
import UIKit

// MARK: - Grayscale brush mask rasterizer

/// Draws recorded strokes into an 8-bit grayscale bitmap: black background,
/// soft white stamps for paint, soft black stamps for the eraser. Used as the
/// mask input of CIBlendWithMask (white = retouched pixels show through).
enum RetouchMaskBuilder {
    static func buildMask(strokes: [RetouchStroke], pixelSize: CGSize) -> CGImage? {
        let width = Int(pixelSize.width.rounded())
        let height = Int(pixelSize.height.rounded())
        // Upper bound keeps a corrupt extent from allocating gigabytes.
        guard width > 0, height > 0, width * height <= 64_000_000 else { return nil }

        let gray = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: gray,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        context.setFillColor(CGColor(colorSpace: gray, components: [0, 1]) ?? CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        for stroke in strokes {
            stamp(stroke, into: context, width: CGFloat(width), height: CGFloat(height), space: gray)
        }
        return context.makeImage()
    }

    private static func stamp(_ stroke: RetouchStroke, into context: CGContext, width: CGFloat, height: CGFloat, space: CGColorSpace) {
        guard !stroke.points.isEmpty else { return }
        let shortEdge = min(width, height)
        let radius = max(2, CGFloat(stroke.brushSize) * shortEdge)
        let value: CGFloat = stroke.isEraser ? 0 : 1
        guard
            let inner = CGColor(colorSpace: space, components: [value, 0.95]),
            let mid = CGColor(colorSpace: space, components: [value, 0.8]),
            let outer = CGColor(colorSpace: space, components: [value, 0]),
            let gradient = CGGradient(
                colorsSpace: space,
                colors: [inner, mid, outer] as CFArray,
                locations: [0, 0.55, 1]
            )
        else { return }

        // Normalized top-left coords -> CoreGraphics bottom-left pixels.
        let pixelPoints = stroke.points.map {
            CGPoint(x: $0.x * width, y: (1 - $0.y) * height)
        }

        for point in interpolate(pixelPoints, spacing: max(1.5, radius * 0.35)) {
            context.drawRadialGradient(
                gradient,
                startCenter: point,
                startRadius: 0,
                endCenter: point,
                endRadius: radius,
                options: []
            )
        }
    }

    /// Evenly spaced stamp centers along the polyline (single point for a tap).
    private static func interpolate(_ points: [CGPoint], spacing: CGFloat) -> [CGPoint] {
        guard points.count > 1 else { return points }
        var result: [CGPoint] = [points[0]]
        var carried: CGFloat = 0
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            let dx = b.x - a.x, dy = b.y - a.y
            let length = (dx * dx + dy * dy).squareRoot()
            guard length > 0.0001 else { continue }
            var travelled = spacing - carried
            while travelled <= length {
                let t = travelled / length
                result.append(CGPoint(x: a.x + dx * t, y: a.y + dy * t))
                travelled += spacing
            }
            carried = length - (travelled - spacing)
            if result.count > 12_000 { return result } // hard cap for safety
        }
        if let last = points.last, result.last != last { result.append(last) }
        return result
    }
}

// MARK: - Paint capture overlay

/// Transparent layer placed exactly over the fitted preview image. Converts
/// drag gestures into normalized stroke points and shows a brush cursor.
struct RetouchCanvasView: View {
    @ObservedObject var viewModel: EditorViewModel
    @State private var cursorLocation: CGPoint?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard size.width > 1, size.height > 1 else { return }
                            let normalized = CGPoint(
                                x: min(max(value.location.x / size.width, 0), 1),
                                y: min(max(value.location.y / size.height, 0), 1)
                            )
                            if cursorLocation == nil {
                                viewModel.beginRetouchStroke(at: normalized)
                            } else {
                                viewModel.continueRetouchStroke(to: normalized)
                            }
                            cursorLocation = value.location
                        }
                        .onEnded { _ in
                            viewModel.endRetouchStroke()
                            cursorLocation = nil
                        }
                )
                .overlay {
                    if let cursor = cursorLocation {
                        let diameter = CGFloat(viewModel.brushSize) * min(size.width, size.height) * 2
                        Circle()
                            .stroke(viewModel.eraserOn ? SLDesign.danger : SLDesign.amber, lineWidth: 1.5)
                            .background(Circle().fill(Color.white.opacity(0.12)))
                            .frame(width: diameter, height: diameter)
                            .position(cursor)
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

// MARK: - Retouch panel

struct RetouchPanel: View {
    @ObservedObject var viewModel: EditorViewModel

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                ForEach(RetouchTool.allCases) { tool in
                    toolButton(tool)
                }
            }

            HStack(spacing: 12) {
                Image(systemName: "circle")
                    .font(.system(size: 9))
                    .foregroundStyle(SLDesign.creamDim)
                Slider(value: $viewModel.brushSize, in: 0.02...0.14)
                    .tint(SLDesign.amber)
                Image(systemName: "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(SLDesign.creamDim)
            }

            HStack(spacing: 10) {
                Button {
                    viewModel.eraserOn.toggle()
                } label: {
                    Label("Eraser", systemImage: "eraser")
                        .font(SLDesign.panelFont(12))
                        .foregroundStyle(viewModel.eraserOn ? SLDesign.bg : SLDesign.cream)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            Capsule().fill(viewModel.eraserOn ? SLDesign.amber : SLDesign.surfaceHi)
                        )
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    viewModel.clearStrokes(for: viewModel.activeRetouchTool)
                } label: {
                    Label("Clear \(viewModel.activeRetouchTool.title.capitalized)", systemImage: "trash")
                        .font(SLDesign.panelFont(12))
                        .foregroundStyle(clearEnabled ? SLDesign.danger : SLDesign.creamDim)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(SLDesign.surfaceHi))
                }
                .buttonStyle(.plain)
                .disabled(!clearEnabled)
            }

            Text("Paint on the photo to \(hint)")
                .font(SLDesign.panelFont(11, weight: .medium))
                .foregroundStyle(SLDesign.creamDim)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var clearEnabled: Bool {
        viewModel.strokeCount(for: viewModel.activeRetouchTool) > 0
    }

    private var hint: String {
        switch viewModel.activeRetouchTool {
        case .smooth: return "soften skin and texture."
        case .detail: return "sharpen fine detail."
        case .brighten: return "gently lift exposure."
        }
    }

    private func toolButton(_ tool: RetouchTool) -> some View {
        let selected = viewModel.activeRetouchTool == tool
        return Button {
            viewModel.activeRetouchTool = tool
        } label: {
            VStack(spacing: 4) {
                Image(systemName: tool.icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(tool.title)
                    .font(SLDesign.panelFont(10))
            }
            .foregroundStyle(selected ? SLDesign.amber : SLDesign.creamDim)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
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
}
