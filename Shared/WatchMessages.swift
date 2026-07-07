import Foundation

/// Message vocabulary shared between the iPhone app and the watch companion.
/// Dictionary messages carry a `kind`; binary frames are prefixed with one tag byte.
enum WatchMsg {
    // Dictionary keys
    static let kind = "kind"
    static let timerSeconds = "timerSeconds"

    // `kind` values
    static let kindCapture = "capture"   // watch -> phone: take a photo
    static let kindPing = "ping"         // watch -> phone: reachability check
    static let kindPong = "pong"         // phone -> watch: ping reply
    static let kindCameraActive = "cameraActive" // phone -> watch: viewfinder open (Bool in `value`)
    static let value = "value"

    // First byte of sendMessageData payloads
    static let framePrefixViewfinder: UInt8 = 0  // JPEG follows: live viewfinder
    static let framePrefixCaptured: UInt8 = 1    // JPEG follows: confirmed capture
}
