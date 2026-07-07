import SwiftUI
import UIKit

// MARK: - Camera carousel chip

struct CameraModelChip: View {
    let model: RetroCameraModel
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.accent)
                .frame(width: 10, height: 10)
                .shadow(color: isSelected ? model.accent.opacity(0.7) : .clear, radius: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.name)
                    .font(SLDesign.panelFont(13))
                    .foregroundStyle(isSelected ? SLDesign.cream : SLDesign.creamDim)
                Text(model.tagline)
                    .font(SLDesign.panelFont(9, weight: .medium))
                    .foregroundStyle(SLDesign.creamDim)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isSelected ? SLDesign.surfaceHi : SLDesign.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isSelected ? model.accent.opacity(0.8) : Color.white.opacity(0.05),
                              lineWidth: 1)
        )
    }
}

// MARK: - Small control chip (flash / timer / grid / date)

struct CameraControlChip: View {
    let icon: String
    let label: String
    var isActive: Bool
    var activeColor: Color = SLDesign.cream
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                Text(label)
                    .font(SLDesign.stampFont(8))
            }
            .foregroundStyle(isActive ? activeColor : SLDesign.creamDim)
            .frame(width: 60, height: 46)
            .background(
                RoundedRectangle(cornerRadius: 9)
                    .fill(isActive ? SLDesign.surfaceHi : SLDesign.bg.opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(isActive ? activeColor.opacity(0.4) : Color.white.opacity(0.06),
                                  lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Shutter button press style

struct CameraShutterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

// MARK: - Rule-of-thirds grid

struct ViewfinderGridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                let w = geo.size.width
                let h = geo.size.height
                for i in 1...2 {
                    let x = w * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: h))
                    let y = h * CGFloat(i) / 3
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: w, y: y))
                }
            }
            .stroke(SLDesign.cream.opacity(0.28), lineWidth: 0.8)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Tap-to-focus reticle

struct ViewfinderFocusReticle: View {
    let isSettled: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .strokeBorder(SLDesign.amber, lineWidth: 1.5)
            .frame(width: isSettled ? 58 : 84, height: isSettled ? 58 : 84)
            .opacity(isSettled ? 0.9 : 0.6)
            .allowsHitTesting(false)
    }
}

// MARK: - Permission denied

struct CameraPermissionView: View {
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.on.rectangle")
                .font(.system(size: 42))
                .foregroundStyle(SLDesign.creamDim)
            Text("Camera access is off")
                .font(SLDesign.panelFont(20, weight: .bold))
                .foregroundStyle(SLDesign.cream)
            Text("SedatedLens needs the camera to shoot. You can turn access back on in Settings.")
                .font(SLDesign.panelFont(14, weight: .medium))
                .foregroundStyle(SLDesign.creamDim)
                .multilineTextAlignment(.center)
            Button(action: openSettings) {
                Text("Open Settings")
                    .font(SLDesign.panelFont(15))
                    .foregroundStyle(SLDesign.bg)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(Capsule().fill(SLDesign.amber))
            }
            .buttonStyle(.plain)
        }
        .padding(32)
    }
}
