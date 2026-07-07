import Foundation
import WatchConnectivity

/// iOS side of the watch link. Receives remote-shutter requests from the watch
/// companion and relays small viewfinder / capture JPEGs back to it.
final class PhoneSessionManager: NSObject, WCSessionDelegate, WatchLinking {
    static let shared = PhoneSessionManager()

    /// Fired on the main thread when the watch asks for a photo (WatchLinking).
    var onRemoteCapture: ((Int) -> Void)?

    private let activationLock = NSLock()
    private var hasActivated = false

    private override init() {
        super.init()
    }

    // MARK: - WatchLinking

    var isReachable: Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        return session.activationState == .activated && session.isReachable
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        // Idempotent: WCSession.activate() should only be issued once per launch.
        activationLock.lock()
        let firstCall = !hasActivated
        hasActivated = true
        activationLock.unlock()
        if firstCall {
            session.activate()
        }
    }

    func sendViewfinderFrame(_ jpegData: Data) {
        sendFrame(jpegData, taggedWith: WatchMsg.framePrefixViewfinder)
    }

    func notifyCaptureCompleted(thumbnail jpegData: Data) {
        sendFrame(jpegData, taggedWith: WatchMsg.framePrefixCaptured)
    }

    private func sendFrame(_ jpegData: Data, taggedWith prefix: UInt8) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        var payload = Data(capacity: jpegData.count + 1)
        payload.append(prefix)
        payload.append(jpegData)
        // Frames are best-effort: drops while the link is congested are expected,
        // so errors are intentionally ignored.
        session.sendMessageData(payload, replyHandler: nil, errorHandler: nil)
    }

    // MARK: - Incoming messages

    private func handle(_ message: [String: Any], reply: (([String: Any]) -> Void)?) {
        switch message[WatchMsg.kind] as? String {
        case WatchMsg.kindCapture:
            let timer = message[WatchMsg.timerSeconds] as? Int ?? 0
            DispatchQueue.main.async { [weak self] in
                self?.onRemoteCapture?(timer)
            }
            reply?(["ok": true])
        case WatchMsg.kindPing:
            reply?([WatchMsg.kind: WatchMsg.kindPong])
        default:
            // Unknown kinds still get a reply so the watch never waits out a timeout.
            reply?([:])
        }
    }

    // MARK: - WCSessionDelegate

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        // Reachability is queried on demand; nothing to cache here.
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // After the user switches to a different watch the session must be
        // re-activated for the new counterpart.
        session.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handle(message, reply: nil)
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        handle(message, reply: replyHandler)
    }
}
