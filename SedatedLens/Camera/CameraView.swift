import SwiftUI
import AVFoundation
import CoreImage
import UIKit

// MARK: - Viewfinder render pipeline

/// Bridges CameraService frames to the screen: downsamples, runs the selected
/// look through FilterEngine, and publishes the result. Frames arriving while
/// a render is in flight are dropped so work never queues up. Also streams a
/// small filtered frame to the watch about once per second.
final class ViewfinderPipeline: ObservableObject {
    @Published private(set) var preview: UIImage?

    /// Set from the main thread while the camera screen is visible.
    weak var watchLink: WatchLinking?

    private let lock = NSLock()
    private var camera: RetroCameraModel?
    private var dateStampOn = false
    private var inFlight = false
    private var lastWatchSend = Date.distantPast
    private let renderQueue = DispatchQueue(
        label: "com.nicksepka.sedatedlens.viewfinder.render", qos: .userInitiated)

    func configure(camera: RetroCameraModel, dateStamp: Bool) {
        lock.lock()
        self.camera = camera
        self.dateStampOn = dateStamp
        lock.unlock()
    }

    /// Called on the capture session queue.
    func ingest(_ frame: CIImage) {
        lock.lock()
        guard !inFlight, let camera else {
            lock.unlock()
            return
        }
        let stamp = dateStampOn
        inFlight = true
        lock.unlock()

        renderQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.lock.lock()
                self.inFlight = false
                self.lock.unlock()
            }

            let engine = FilterEngine.shared
            let longEdge = max(frame.extent.width, frame.extent.height)
            var input = frame
            if longEdge > 720 {
                let s = 720 / longEdge
                input = frame.transformed(by: CGAffineTransform(scaleX: s, y: s))
            }
            let rendered = engine.render(input, camera: camera, timestamp: stamp ? Date() : nil)
            let ui = engine.uiImage(from: rendered)

            self.sendWatchFrameIfDue(rendered, engine: engine)

            if let ui {
                DispatchQueue.main.async { self.preview = ui }
            }
        }
    }

    private func sendWatchFrameIfDue(_ rendered: CIImage, engine: FilterEngine) {
        guard let link = watchLink, link.isReachable else { return }
        let now = Date()
        lock.lock()
        let due = now.timeIntervalSince(lastWatchSend) >= 1.0
        if due { lastWatchSend = now }
        lock.unlock()
        guard due, rendered.extent.width > 0 else { return }

        let scale = 160 / rendered.extent.width
        let small = rendered.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        if let data = engine.jpegData(from: small, quality: 0.45) {
            link.sendViewfinderFrame(data)
        }
    }
}

// MARK: - Camera screen

struct CameraView: View {
    private let onCapture: (UIImage, RetroCameraModel) -> Void

    init(onCapture: @escaping (UIImage, RetroCameraModel) -> Void) {
        self.onCapture = onCapture
    }

    @StateObject private var service = CameraService()
    @StateObject private var pipeline = ViewfinderPipeline()

    @State private var selectedCameraID: String?
    @State private var flashMode: AVCaptureDevice.FlashMode = .off
    @State private var timerSetting = 0          // 0 / 3 / 10 seconds
    @State private var countdown: Int?
    @State private var countdownTimer: Timer?
    @State private var gridOn = false
    @State private var dateStampOn = false
    @State private var lastThumbnail: UIImage?
    @State private var shutterBlink = false
    @State private var focusPoint: CGPoint?
    @State private var focusSettled = false
    @State private var baseZoom: CGFloat = 1

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    private var cameras: [RetroCameraModel] { RetroCameraModel.all }

    // Defensive fallback only; RetroCameraModel.all is contracted to be non-empty.
    private static let bareLens = RetroCameraModel(
        id: "bare-lens", name: "Bare Lens", tagline: "No look applied", accent: SLDesign.amber)

    private var selectedCamera: RetroCameraModel {
        cameras.first { $0.id == selectedCameraID } ?? cameras.first ?? Self.bareLens
    }

    var body: some View {
        ZStack {
            SLDesign.bg.ignoresSafeArea()
            if service.authorizationDenied {
                CameraPermissionView(openSettings: openSettings)
            } else {
                VStack(spacing: 0) {
                    statusBar
                    viewfinder
                    cameraCarousel
                        .padding(.top, 14)
                    Spacer(minLength: 8)
                    controlBar
                }
            }
        }
        .onAppear(perform: handleAppear)
        .onDisappear(perform: handleDisappear)
        .onChange(of: selectedCameraID) {
            dateStampOn = selectedCamera.dateStampDefault
            UISelectionFeedbackGenerator().selectionChanged()
            syncPipeline()
        }
        .onChange(of: dateStampOn) { syncPipeline() }
        .onChange(of: service.position) { baseZoom = 1 }
        .onChange(of: scenePhase) {
            switch scenePhase {
            case .active: service.start()
            case .background: service.stop()
            default: break
            }
        }
    }

    // MARK: Status bar

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle().fill(selectedCamera.accent).frame(width: 8, height: 8)
            Text(selectedCamera.name.uppercased())
                .font(SLDesign.panelFont(13))
                .foregroundStyle(SLDesign.cream)
                .lineLimit(1)
            Spacer()
            if !service.isCameraAvailable {
                Text("SIM")
                    .font(SLDesign.stampFont(9))
                    .foregroundStyle(SLDesign.creamDim)
            }
            if timerSetting > 0 {
                Label("\(timerSetting)s", systemImage: "timer")
                    .font(SLDesign.stampFont(10))
                    .foregroundStyle(SLDesign.creamDim)
            }
            if flashMode != .off {
                Image(systemName: flashMode == .on ? "bolt.fill" : "bolt.badge.a.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SLDesign.amber)
            }
            if dateStampOn {
                Text("DATE")
                    .font(SLDesign.stampFont(10))
                    .foregroundStyle(SLDesign.amber)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 4).fill(SLDesign.amber.opacity(0.15)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: Viewfinder

    private var viewfinder: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let image = pipeline.preview {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    VStack(spacing: 10) {
                        ProgressView().tint(SLDesign.creamDim)
                        Text("WARMING UP")
                            .font(SLDesign.stampFont(11))
                            .foregroundStyle(SLDesign.creamDim)
                    }
                }
                if gridOn { ViewfinderGridOverlay() }
                if let point = focusPoint {
                    ViewfinderFocusReticle(isSettled: focusSettled).position(point)
                }
                if let remaining = countdown {
                    countdownOverlay(remaining)
                }
                Color.black
                    .opacity(shutterBlink ? 0.85 : 0)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(magnifyGesture)
            .onTapGesture(coordinateSpace: .local) { location in
                handleTap(location, in: geo.size)
            }
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .topTrailing) { zoomBadge }
        .padding(.horizontal, 12)
    }

    private func countdownOverlay(_ remaining: Int) -> some View {
        ZStack {
            Color.black.opacity(0.45)
            Text("\(remaining)")
                .font(SLDesign.stampFont(110))
                .foregroundStyle(SLDesign.amber)
                .shadow(color: SLDesign.amber.opacity(0.6), radius: 18)
                .contentTransition(.numericText(countsDown: true))
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private var zoomBadge: some View {
        if service.zoomFactor > 1.02 {
            Text(String(format: "%.1f×", service.zoomFactor))
                .font(SLDesign.stampFont(11))
                .foregroundStyle(SLDesign.cream)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .padding(10)
                .allowsHitTesting(false)
        }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                service.setZoom(baseZoom * value.magnification)
            }
            .onEnded { _ in
                baseZoom = max(service.zoomFactor, 1)
            }
    }

    private func handleTap(_ location: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let normalized = CGPoint(x: min(max(location.x / size.width, 0), 1),
                                 y: min(max(location.y / size.height, 0), 1))
        service.focus(at: service.focusDevicePoint(fromNormalized: normalized))

        withAnimation(.spring(duration: 0.25)) {
            focusPoint = location
            focusSettled = false
        }
        withAnimation(.easeOut(duration: 0.3).delay(0.15)) {
            focusSettled = true
        }
        let placed = location
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            if focusPoint == placed {
                withAnimation(.easeOut(duration: 0.2)) { focusPoint = nil }
            }
        }
    }

    // MARK: Camera carousel

    private var cameraCarousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(cameras) { model in
                    CameraModelChip(model: model, isSelected: model.id == selectedCameraID)
                        .id(model.id)
                        .onTapGesture {
                            withAnimation(.snappy) { selectedCameraID = model.id }
                        }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16)
        }
        .scrollPosition(id: $selectedCameraID, anchor: .center)
        .scrollTargetBehavior(.viewAligned)
    }

    // MARK: Control bar

    private var controlBar: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                if service.isFlashAvailable {
                    CameraControlChip(
                        icon: flashIcon,
                        label: flashLabel,
                        isActive: flashMode != .off,
                        activeColor: SLDesign.amber,
                        action: cycleFlash)
                }
                CameraControlChip(
                    icon: "timer",
                    label: timerSetting == 0 ? "OFF" : "\(timerSetting)S",
                    isActive: timerSetting > 0,
                    activeColor: SLDesign.amber,
                    action: cycleTimer)
                CameraControlChip(
                    icon: "squareshape.split.3x3",
                    label: "GRID",
                    isActive: gridOn,
                    action: { gridOn.toggle() })
                CameraControlChip(
                    icon: "calendar",
                    label: "DATE",
                    isActive: dateStampOn,
                    activeColor: SLDesign.amber,
                    action: { dateStampOn.toggle() })
            }
            HStack {
                thumbnailWell
                Spacer()
                shutterButton
                Spacer()
                flipButton
            }
            .padding(.horizontal, 28)
        }
        .padding(.top, 16)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(SLDesign.surface.ignoresSafeArea(edges: .bottom))
    }

    private var flashIcon: String {
        switch flashMode {
        case .on: return "bolt.fill"
        case .auto: return "bolt.badge.a.fill"
        default: return "bolt.slash.fill"
        }
    }

    private var flashLabel: String {
        switch flashMode {
        case .on: return "ON"
        case .auto: return "AUTO"
        default: return "OFF"
        }
    }

    private var thumbnailWell: some View {
        Group {
            if let thumb = lastThumbnail {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 8).fill(SLDesign.bg)
            }
        }
        .frame(width: 46, height: 58)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.12)))
    }

    private var shutterButton: some View {
        Button {
            if countdown != nil {
                cancelCountdown()
            } else {
                beginCapture(timerSeconds: timerSetting)
            }
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(SLDesign.cream.opacity(0.35), lineWidth: 3)
                    .frame(width: 84, height: 84)
                Circle()
                    .fill(SLDesign.cream)
                    .frame(width: 68, height: 68)
                if countdown != nil {
                    Image(systemName: "xmark")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(SLDesign.bg)
                }
            }
        }
        .buttonStyle(CameraShutterButtonStyle())
        .accessibilityLabel(countdown == nil ? "Shutter" : "Cancel timer")
    }

    private var flipButton: some View {
        Button {
            service.switchCamera()
            baseZoom = 1
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath.camera")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(SLDesign.cream)
                .frame(width: 52, height: 52)
                .background(Circle().fill(SLDesign.surfaceHi))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Flip camera")
    }

    // MARK: Control actions

    private func cycleFlash() {
        switch flashMode {
        case .off: flashMode = .on
        case .on: flashMode = .auto
        default: flashMode = .off
        }
    }

    private func cycleTimer() {
        switch timerSetting {
        case 0: timerSetting = 3
        case 3: timerSetting = 10
        default: timerSetting = 0
        }
    }

    // MARK: Capture flow

    private func beginCapture(timerSeconds: Int) {
        guard countdown == nil else { return }
        guard timerSeconds > 0 else {
            performCapture()
            return
        }
        countdown = timerSeconds
        if timerSeconds <= 3 {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        }
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            guard let remaining = countdown else {
                timer.invalidate()
                return
            }
            let next = remaining - 1
            if next <= 0 {
                timer.invalidate()
                countdownTimer = nil
                countdown = nil
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                performCapture()
            } else {
                withAnimation { countdown = next }
                if next <= 3 {
                    UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                }
            }
        }
    }

    private func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdown = nil
    }

    private func performCapture() {
        let camera = selectedCamera
        let stampDate: Date? = dateStampOn ? Date() : nil

        withAnimation(.easeOut(duration: 0.08)) { shutterBlink = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            withAnimation(.easeIn(duration: 0.15)) { shutterBlink = false }
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        service.capturePhoto(flash: flashMode) { raw in
            guard let raw else { return }
            guard let input = CIImage(image: raw) else {
                // Filtering is impossible; deliver the unfiltered shot rather
                // than dropping it.
                deliver(raw, camera: camera, watchThumbnail: nil)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let engine = FilterEngine.shared
                let rendered = engine.render(input, camera: camera, timestamp: stampDate)
                let final = engine.uiImage(from: rendered) ?? raw

                var thumbnailData: Data?
                if rendered.extent.width > 0 {
                    let scale = 200 / rendered.extent.width
                    let small = rendered.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    thumbnailData = engine.jpegData(from: small, quality: 0.6)
                }
                DispatchQueue.main.async {
                    deliver(final, camera: camera, watchThumbnail: thumbnailData)
                }
            }
        }
    }

    private func deliver(_ image: UIImage, camera: RetroCameraModel, watchThumbnail: Data?) {
        lastThumbnail = image
        onCapture(image, camera)
        if let watchThumbnail {
            PhoneSessionManager.shared.notifyCaptureCompleted(thumbnail: watchThumbnail)
        }
    }

    // MARK: Lifecycle

    private func handleAppear() {
        if selectedCameraID == nil {
            selectedCameraID = cameras.first?.id
            dateStampOn = selectedCamera.dateStampDefault
        }
        service.onPreviewFrame = { [weak pipeline] frame in
            pipeline?.ingest(frame)
        }
        syncPipeline()
        service.start()

        let link = PhoneSessionManager.shared
        link.activate()
        // WatchLinking fires this on the main thread.
        link.onRemoteCapture = { seconds in
            beginCapture(timerSeconds: seconds)
        }
        pipeline.watchLink = link
    }

    private func handleDisappear() {
        PhoneSessionManager.shared.onRemoteCapture = nil
        pipeline.watchLink = nil
        cancelCountdown()
        service.onPreviewFrame = nil
        service.stop()
    }

    private func syncPipeline() {
        pipeline.configure(camera: selectedCamera, dateStamp: dateStampOn)
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }
}
