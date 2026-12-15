import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Holds the phone's snapshot of today's workout and sends the watch's actions back.
@Observable final class WatchSync: NSObject, WCSessionDelegate {
    private(set) var snapshot: WatchSnapshot?
    @ObservationIgnored private var hapticTask: Task<Void, Never>?
    @ObservationIgnored private let cacheKey = "lastSnapshot"

    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: cacheKey) {
            snapshot = try? JSONDecoder().decode(WatchSnapshot.self, from: data)
        }
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    /// Live numbers: worth sending only while the phone is listening, never queued.
    func sendVitals(bpm: Double, energy: Double) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(SyncCoding.encode(WatchCommand.vitals(bpm: bpm, energy: energy), key: SyncCoding.commandKey), replyHandler: nil) { error in
            print("WatchSync: vitals not delivered: \(error)")
        }
    }

    /// Applies the command locally right away, then delivers it to the phone (queued if out of range).
    func send(_ cmd: WatchCommand) {
        if let s = snapshot { set(s.applying(cmd)) }
        let payload = SyncCoding.encode(cmd, key: SyncCoding.commandKey)
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil) { _ in session.transferUserInfo(payload) }
        } else {
            session.transferUserInfo(payload)
        }
    }

    private func set(_ s: WatchSnapshot?) {
        snapshot = s
        if let s, let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        } else {
            UserDefaults.standard.removeObject(forKey: cacheKey)
        }
        scheduleHaptics()
    }

    /// Tap when rest is up, and again 30 s later if you haven't started.
    private func scheduleHaptics() {
        hapticTask?.cancel()
        guard let start = snapshot?.restStart, let target = snapshot?.restTarget else { return }
        let end = start.addingTimeInterval(TimeInterval(target))
        hapticTask = Task { @MainActor in
            for (at, haptic) in [(end, WKHapticType.notification), (end.addingTimeInterval(30), .retry)] {
                let wait = at.timeIntervalSinceNow
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                if Task.isCancelled { return }
                if wait > -1 { WKInterfaceDevice.current().play(haptic) }
            }
        }
    }

    private func apply(context: [String: Any]) {
        let s = SyncCoding.decode(WatchSnapshot.self, from: context, key: SyncCoding.snapshotKey)
        DispatchQueue.main.async { self.set(s) }
    }

    // MARK: WCSessionDelegate (called on a background queue)
    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error { print("WatchSync: activation failed: \(error)"); return }
        if !session.receivedApplicationContext.isEmpty { apply(context: session.receivedApplicationContext) }
    }
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        apply(context: applicationContext)
    }
}
