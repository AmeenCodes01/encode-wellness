import ARKit
import Foundation

/// Watches the driver's eyes with the front TrueDepth camera (ARKit face tracking, works in the dark)
/// and summarises the last 60 s as numbers. No video is stored or sent.
///
/// ARKit already gives eye closure (eyeBlinkLeft/Right) and mouth opening (jawOpen) as 0...1;
/// this class only counts them:
/// - perclos: fraction of time both eyes were more than 80% closed (standard drowsiness measure)
/// - longBlinks: closures longer than 0.4 s (microsleep onset)
/// - yawns: mouth wide open for more than 1.5 s
final class FaceAlertness: NSObject, ARSessionDelegate {
    struct Snapshot { let perclos: Double; let longBlinks: Int; let yawns: Int }

    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }

    /// Called on the main queue the moment both eyes have stayed shut for `microsleepSeconds`,
    /// once per closure. Don't wait for the 15 s backend update: this is the wake-up alarm.
    var onMicrosleep: (() -> Void)?
    var microsleepSeconds: TimeInterval = 1.5
    private var microsleepFired = false

    private let session = ARSession()
    private let lock = NSLock()
    private let window: TimeInterval = 60
    private var samples: [(t: TimeInterval, closed: Bool)] = []
    private var longBlinkTimes: [TimeInterval] = []
    private var yawnTimes: [TimeInterval] = []
    private var closedSince: TimeInterval?
    private var jawOpenSince: TimeInterval?
    private var yawnCounted = false
    private(set) var isRunning = false

    func start() {
        guard Self.isSupported, !isRunning else { return }
        let config = ARFaceTrackingConfiguration()
        config.providesAudioData = false  // the voice session owns the mic
        session.delegate = self
        session.delegateQueue = DispatchQueue(label: "face-alertness")  // keep 60 fps updates off the main thread
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        session.pause()
        isRunning = false
        lock.lock(); samples = []; longBlinkTimes = []; yawnTimes = []; closedSince = nil; jawOpenSince = nil; microsleepFired = false; lock.unlock()
    }

    /// Nil until there are 10 s of face data (camera off, face not visible, or just started).
    func snapshot() -> Snapshot? {
        lock.lock(); defer { lock.unlock() }
        guard let first = samples.first, let last = samples.last, last.t - first.t >= 10 else { return nil }
        let closed = samples.filter(\.closed).count
        return Snapshot(perclos: Double(closed) / Double(samples.count),
                        longBlinks: longBlinkTimes.count, yawns: yawnTimes.count)
    }

    // MARK: ARSessionDelegate (called on ARKit's queue, ~60 times a second)

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        guard let face = anchors.compactMap({ $0 as? ARFaceAnchor }).first, face.isTracked else { return }
        let blink = min(face.blendShapes[.eyeBlinkLeft]?.doubleValue ?? 0, face.blendShapes[.eyeBlinkRight]?.doubleValue ?? 0)
        let jaw = face.blendShapes[.jawOpen]?.doubleValue ?? 0
        record(t: ProcessInfo.processInfo.systemUptime, eyesClosed: blink > 0.8, mouthOpen: jaw > 0.6)
    }

    private func record(t: TimeInterval, eyesClosed: Bool, mouthOpen: Bool) {
        var fireMicrosleep = false
        defer { if fireMicrosleep { DispatchQueue.main.async { self.onMicrosleep?() } } }  // after the lock is released
        lock.lock(); defer { lock.unlock() }
        samples.append((t, eyesClosed))

        if eyesClosed {
            if closedSince == nil { closedSince = t }
            if let start = closedSince, !microsleepFired, t - start > microsleepSeconds {
                microsleepFired = true
                fireMicrosleep = true
            }
        } else if let start = closedSince {
            if t - start > 0.4 { longBlinkTimes.append(t) }
            closedSince = nil
            microsleepFired = false
        }

        if mouthOpen {
            if jawOpenSince == nil { jawOpenSince = t; yawnCounted = false }
            if let start = jawOpenSince, !yawnCounted, t - start > 1.5 { yawnTimes.append(t); yawnCounted = true }
        } else {
            jawOpenSince = nil
        }

        let cutoff = t - window
        samples.removeAll { $0.t < cutoff }
        longBlinkTimes.removeAll { $0 < cutoff }
        yawnTimes.removeAll { $0 < cutoff }
    }
}
