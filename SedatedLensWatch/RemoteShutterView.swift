import SwiftUI
import WatchKit

// Contracts.swift (SLDesign) is iOS-only, so the watch keeps its own copy of
// the same dark-hardware palette.
private enum WatchTheme {
    static let bg = Color(red: 0.06, green: 0.06, blue: 0.07)
    static let surface = Color(red: 0.12, green: 0.12, blue: 0.14)
    static let surfaceHi = Color(red: 0.18, green: 0.18, blue: 0.21)
    static let cream = Color(red: 0.96, green: 0.93, blue: 0.86)
    static let creamDim = Color(red: 0.96, green: 0.93, blue: 0.86).opacity(0.55)
    static let amber = Color(red: 1.0, green: 0.62, blue: 0.16)
    static let danger = Color(red: 0.95, green: 0.30, blue: 0.25)
    static let linked = Color(red: 0.35, green: 0.85, blue: 0.45)
}

/// One-screen remote shutter: relayed live viewfinder, 0/3/10s self-timer,
/// and a big circular shutter button.
struct RemoteShutterView: View {
    @StateObject private var session = WatchSessionManager.shared

    @State private var timerChoice = 0
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var showCaptureFlash = false
    @State private var flashTask: Task<Void, Never>?

    private let timerOptions = [0, 3, 10]

    var body: some View {
        ZStack {
            WatchTheme.bg.ignoresSafeArea()
            // Side-by-side: the full 3:4 viewfinder fits the screen height on
            // the left; status, timer and shutter share a column on the right.
            // Everything is derived from the real screen size so the whole
            // remote is visible at once on every watch size — no scrolling.
            GeometryReader { geo in
                let vfWidth = min(geo.size.width * 0.56, geo.size.height * 0.70)
                HStack(alignment: .center, spacing: 6) {
                    viewfinder
                        .frame(width: vfWidth, height: vfWidth * 4 / 3)
                    VStack(spacing: 3) {
                        statusLine
                        Spacer(minLength: 2)
                        timerColumn
                        Spacer(minLength: 2)
                        shutterButton(size: min(46, geo.size.height * 0.26))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .padding(.horizontal, 3)
        }
        .onAppear {
            session.activate()
            session.ping()
        }
        .onChange(of: session.lastCapture) { _, shot in
            guard shot != nil else { return }
            flashCapture()
        }
        .onChange(of: session.isWaitingForCapture) { _, waiting in
            if !waiting {
                countdownTask?.cancel()
                countdown = nil
            }
        }
    }

    // MARK: - Viewfinder

    private var viewfinder: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(WatchTheme.surface)
            .overlay {
                if showCaptureFlash, let shot = session.lastCapture {
                    capturedOverlay(shot)
                } else if let frame = session.viewfinderImage {
                    // Fit, not fill: the wearer sees the entire frame the
                    // phone will capture, letterboxed if aspects differ.
                    Image(uiImage: frame)
                        .resizable()
                        .scaledToFit()
                } else {
                    placeholder
                }
            }
            .overlay {
                if let countdown {
                    Color.black.opacity(0.45)
                    Text("\(countdown)")
                        .font(.system(size: 34, weight: .heavy, design: .rounded))
                        .foregroundStyle(WatchTheme.amber)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topTrailing) {
                // Subtle link indicator.
                Circle()
                    .fill(session.isPhoneReachable ? WatchTheme.linked : WatchTheme.danger)
                    .frame(width: 6, height: 6)
                    .padding(6)
            }
    }

    private var placeholder: some View {
        VStack(spacing: 4) {
            Image(systemName: "iphone.gen3")
                .font(.system(size: 14))
                .foregroundStyle(WatchTheme.creamDim)
            Text("Open SedatedLens on iPhone")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(WatchTheme.creamDim)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 4)
        }
    }

    private func capturedOverlay(_ shot: UIImage) -> some View {
        ZStack {
            Image(uiImage: shot)
                .resizable()
                .scaledToFill()
            Color.black.opacity(0.25)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(WatchTheme.amber)
        }
    }

    // MARK: - Status

    private var statusLine: some View {
        let status = statusText
        return Text(status.0)
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
            .foregroundStyle(status.1)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
    }

    private var statusText: (String, Color) {
        if session.captureFailed { return ("NO REPLY - TRY AGAIN", WatchTheme.danger) }
        if let countdown { return ("TIMER \(countdown)", WatchTheme.amber) }
        if session.isWaitingForCapture { return ("CAPTURING...", WatchTheme.amber) }
        return session.isPhoneReachable
            ? ("READY", WatchTheme.creamDim)
            : ("WAITING FOR IPHONE", WatchTheme.creamDim)
    }

    // MARK: - Timer picker

    private var timerColumn: some View {
        VStack(spacing: 3) {
            ForEach(timerOptions, id: \.self) { seconds in
                let selected = timerChoice == seconds
                Button {
                    timerChoice = seconds
                } label: {
                    Text(seconds == 0 ? "OFF" : "\(seconds)s")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(selected ? WatchTheme.amber.opacity(0.25) : WatchTheme.surface)
                        )
                        .overlay(
                            Capsule().strokeBorder(selected ? WatchTheme.amber : .clear, lineWidth: 1)
                        )
                        .foregroundStyle(selected ? WatchTheme.amber : WatchTheme.creamDim)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Shutter

    private var shutterEnabled: Bool {
        session.isPhoneReachable && !session.isWaitingForCapture
    }

    private func shutterButton(size: CGFloat) -> some View {
        Button(action: fireShutter) {
            ZStack {
                Circle()
                    .strokeBorder(WatchTheme.cream.opacity(shutterEnabled ? 0.9 : 0.3), lineWidth: 2.5)
                if session.isWaitingForCapture {
                    ProgressView()
                        .tint(WatchTheme.amber)
                } else {
                    Circle()
                        .fill(shutterEnabled ? WatchTheme.amber : WatchTheme.surfaceHi)
                        .padding(4)
                }
            }
        }
        .frame(width: size, height: size)
        .buttonStyle(.plain)
        .disabled(!shutterEnabled)
    }

    private func fireShutter() {
        guard shutterEnabled else { return }
        WKInterfaceDevice.current().play(.start)
        session.requestCapture(timerSeconds: timerChoice)
        if timerChoice > 0, session.isWaitingForCapture {
            startCountdown(timerChoice)
        }
    }

    // MARK: - Local effects

    /// Mirrors the phone-side self-timer so the wearer sees the countdown.
    private func startCountdown(_ seconds: Int) {
        countdownTask?.cancel()
        countdown = seconds
        countdownTask = Task {
            var remaining = seconds
            while remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                remaining -= 1
                countdown = remaining > 0 ? remaining : nil
            }
        }
    }

    private func flashCapture() {
        flashTask?.cancel()
        withAnimation(.easeIn(duration: 0.15)) {
            showCaptureFlash = true
        }
        flashTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            if Task.isCancelled { return }
            withAnimation(.easeOut(duration: 0.3)) {
                showCaptureFlash = false
            }
        }
    }
}
