import Foundation
import Combine
import UIKit
import WatchConnectivity
import WatchKit

/// Watch-side connectivity: publishes relayed viewfinder frames and capture
/// confirmations from the phone, and sends shutter requests to it.
final class WatchSessionManager: NSObject, ObservableObject {
    static let shared = WatchSessionManager()

    @Published var viewfinderImage: UIImage?
    @Published var lastCapture: UIImage?
    @Published var isPhoneReachable: Bool = false
    @Published var isWaitingForCapture: Bool = false
    /// True when the most recent capture request failed to send or timed out.
    /// Cleared on the next request or on a successful capture.
    @Published var captureFailed: Bool = false

    private var hasActivated = false
    private var captureTimeoutWorkItem: DispatchWorkItem?

    private override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        guard !hasActivated else { return }
        hasActivated = true
        session.activate()
    }

    /// Ask the phone to take a photo. Call from the main thread.
    func requestCapture(timerSeconds: Int) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            captureFailed = true
            return
        }
        captureFailed = false
        isWaitingForCapture = true
        // The phone runs the self-timer before shooting, so the failure window
        // must include the timer duration on top of a generous transfer budget.
        scheduleCaptureTimeout(after: 15 + TimeInterval(max(0, timerSeconds)))
        session.sendMessage(
            [WatchMsg.kind: WatchMsg.kindCapture, WatchMsg.timerSeconds: timerSeconds],
            replyHandler: { _ in
                // Acknowledged; the captured-frame data message ends the wait.
            },
            errorHandler: { [weak self] _ in
                DispatchQueue.main.async { self?.failCapture() }
            }
        )
    }

    /// Lightweight round-trip used to refresh the reachability indicator.
    func ping() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        session.sendMessage(
            [WatchMsg.kind: WatchMsg.kindPing],
            replyHandler: { [weak self] reply in
                let pong = (reply[WatchMsg.kind] as? String) == WatchMsg.kindPong
                DispatchQueue.main.async {
                    self?.isPhoneReachable = pong || session.isReachable
                }
            },
            errorHandler: { [weak self] _ in
                DispatchQueue.main.async {
                    self?.isPhoneReachable = session.isReachable
                }
            }
        )
    }

    private func scheduleCaptureTimeout(after seconds: TimeInterval) {
        captureTimeoutWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.failCapture()
        }
        captureTimeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    /// Main thread only.
    private func failCapture() {
        captureTimeoutWorkItem?.cancel()
        captureTimeoutWorkItem = nil
        guard isWaitingForCapture else { return }
        isWaitingForCapture = false
        captureFailed = true
        WKInterfaceDevice.current().play(.failure)
    }
}

// MARK: - WCSessionDelegate
extension WatchSessionManager: WCSessionDelegate {
    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let reachable = activationState == .activated && session.isReachable
        DispatchQueue.main.async { [weak self] in
            self?.isPhoneReachable = reachable
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        DispatchQueue.main.async { [weak self] in
            self?.isPhoneReachable = reachable
        }
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        guard messageData.count > 1, let prefix = messageData.first else { return }
        // Decode off the main thread (we are on a WatchConnectivity queue here),
        // publish on the main thread.
        guard let image = UIImage(data: Data(messageData.dropFirst())) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch prefix {
            case WatchMsg.framePrefixViewfinder:
                self.viewfinderImage = image
            case WatchMsg.framePrefixCaptured:
                self.captureTimeoutWorkItem?.cancel()
                self.captureTimeoutWorkItem = nil
                self.lastCapture = image
                self.isWaitingForCapture = false
                self.captureFailed = false
                WKInterfaceDevice.current().play(.success)
            default:
                break
            }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        // The phone may announce viewfinder open/closed; drop the stale frame
        // when the camera screen closes so the placeholder returns.
        guard (message[WatchMsg.kind] as? String) == WatchMsg.kindCameraActive else { return }
        let active = (message[WatchMsg.value] as? Bool) ?? false
        DispatchQueue.main.async { [weak self] in
            if !active {
                self?.viewfinderImage = nil
            }
        }
    }
}
