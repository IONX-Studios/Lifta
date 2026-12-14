import AVFoundation
import SwiftUI
import Vision

/// Live camera that counts a partner's reps from their joint angles. Counting only; you tap to log.
final class RepCamera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    @Published var reps = 0
    @Published var joint: String?
    @Published var points: [CGPoint] = []   // tracked joints, Vision coordinates (0–1, y up)
    @Published var denied = false
    /// What to fix on the last rep (nil = good rep), for the exercise's movement pattern.
    @Published var cue: String?
    @Published var cueRep = 0
    var pattern = ""
    private var rep = FormCoach.Rep()
    private var lastReps = 0
    private var patternOnQueue = ""
    private let speaker = AVSpeechSynthesizer()
    @Published private(set) var front = false
    private var frontOnQueue = false
    private var counter = RepCounter()
    private let queue = DispatchQueue(label: "repcam")
    private var frame = 0

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async { self.denied = !ok }
            guard ok else { return }
            self.queue.async { self.configure(); self.session.startRunning() }
        }
    }
    func stop() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }
    func flip() {
        front.toggle()
        let f = front
        queue.async { self.frontOnQueue = f; self.configure() }
    }
    func reset() { queue.async { self.counter = RepCounter(); self.lastReps = 0; self.rep = FormCoach.Rep(); DispatchQueue.main.async { self.reps = 0; self.cue = nil; self.cueRep = 0 } } }

    func setPattern(_ p: String) { pattern = p; queue.async { self.patternOnQueue = p } }

    private func say(_ s: String) {
        let u = AVSpeechUtterance(string: s)
        u.rate = 0.54
        speaker.stopSpeaking(at: .immediate)
        speaker.speak(u)
    }

    private func configure() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        session.sessionPreset = .hd1280x720
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: frontOnQueue ? .front : .back),
              let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else {
            print("RepCamera: no camera input")
            return
        }
        session.addInput(input)
        let out = AVCaptureVideoDataOutput()
        out.alwaysDiscardsLateVideoFrames = true
        out.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(out) { session.addOutput(out) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frame += 1
        guard frame % 2 == 0, let px = CMSampleBufferGetImageBuffer(buffer) else { return } // ~15 fps is plenty
        let req = VNDetectHumanBodyPoseRequest()
        do { try VNImageRequestHandler(cvPixelBuffer: px, orientation: frontOnQueue ? .leftMirrored : .right).perform([req]) }
        catch { print("RepCamera: pose failed: \(error)"); return }
        guard let obs = req.results?.max(by: { $0.confidence < $1.confidence }),
              let pts = try? obs.recognizedPoints(.all) else { return }
        func p(_ n: VNHumanBodyPoseObservation.JointName) -> CGPoint? { pts[n].flatMap { $0.confidence > 0.3 ? $0.location : nil } }
        func angle(_ a: CGPoint?, _ b: CGPoint?, _ c: CGPoint?) -> Double? {
            guard let a, let b, let c else { return nil }
            let v1 = CGVector(dx: a.x - b.x, dy: a.y - b.y), v2 = CGVector(dx: c.x - b.x, dy: c.y - b.y)
            let d = atan2(v1.dx * v2.dy - v1.dy * v2.dx, v1.dx * v2.dx + v1.dy * v2.dy)
            return abs(Double(d)) * 180 / .pi
        }
        func both(_ l: Double?, _ r: Double?) -> Double? {
            switch (l, r) { case let (l?, r?): return (l + r) / 2; case let (l?, nil): return l; case let (nil, r?): return r; default: return nil }
        }
        var angles: [String: Double?] = [:]
        angles["Elbows"] = both(angle(p(.leftShoulder), p(.leftElbow), p(.leftWrist)), angle(p(.rightShoulder), p(.rightElbow), p(.rightWrist)))
        angles["Knees"] = both(angle(p(.leftHip), p(.leftKnee), p(.leftAnkle)), angle(p(.rightHip), p(.rightKnee), p(.rightAnkle)))
        angles["Hips"] = both(angle(p(.leftShoulder), p(.leftHip), p(.leftKnee)), angle(p(.rightShoulder), p(.rightHip), p(.rightKnee)))
        counter.add(angles.compactMapValues { $0 })
        track(p, angles)
        let shown: [VNHumanBodyPoseObservation.JointName] = [.leftShoulder, .rightShoulder, .leftElbow, .rightElbow, .leftWrist, .rightWrist,
                                                             .leftHip, .rightHip, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle]
        let dots = shown.compactMap(p)
        let r = counter.reps, j = counter.joint
        // A rep just finished: judge it, then start fresh for the next one.
        var finished: (String?, Int)?
        if r > lastReps {
            rep.range = counter.range
            finished = (FormCoach.cue(pattern: patternOnQueue, rep: rep), r)
            lastReps = r
            rep = FormCoach.Rep()
        }
        DispatchQueue.main.async {
            self.reps = r; self.joint = j; self.points = dots
            if let f = finished {
                self.cue = f.0; self.cueRep = f.1
                if let c = f.0 { self.say(c) }
            }
        }
    }

    /// Updates this rep's extremes from one frame's joints.
    private func track(_ p: (VNHumanBodyPoseObservation.JointName) -> CGPoint?, _ angles: [String: Double?]) {
        func ang(_ a: CGPoint?, _ b: CGPoint?, _ c: CGPoint?) -> Double? {
            guard let a, let b, let c else { return nil }
            let d = atan2((a.x - b.x) * (c.y - b.y) - (a.y - b.y) * (c.x - b.x), (a.x - b.x) * (c.x - b.x) + (a.y - b.y) * (c.y - b.y))
            return abs(Double(d)) * 180 / .pi
        }
        if let k = angles["Knees"] ?? nil { rep.minKnee = min(rep.minKnee, k) }
        if let h = angles["Hips"] ?? nil { rep.minHip = min(rep.minHip, h) }
        if let e = angles["Elbows"] ?? nil { rep.minElbow = min(rep.minElbow, e); rep.maxElbow = max(rep.maxElbow, e) }
        let line = [ang(p(.leftShoulder), p(.leftHip), p(.leftAnkle)), ang(p(.rightShoulder), p(.rightHip), p(.rightAnkle))].compactMap { $0 }
        if let l = line.max() { rep.minBodyLine = min(rep.minBodyLine, l) }
        if let lk = p(.leftKnee), let rk = p(.rightKnee), let la = p(.leftAnkle), let ra = p(.rightAnkle), abs(la.x - ra.x) > 0.02 {
            rep.minKneeGap = min(rep.minKneeGap, Double(abs(lk.x - rk.x) / abs(la.x - ra.x)))
        }
        let shoulderY = [p(.leftShoulder)?.y, p(.rightShoulder)?.y].compactMap { $0 }.max()
        let hipY = [p(.leftHip)?.y, p(.rightHip)?.y].compactMap { $0 }.min()
        let torso = Double(max((shoulderY ?? 0.6) - (hipY ?? 0.3), 0.05))
        for (s, e, w) in [(p(.leftShoulder), p(.leftElbow), p(.leftWrist)), (p(.rightShoulder), p(.rightElbow), p(.rightWrist))] {
            if let s, let e {
                let arm = max(hypot(e.x - s.x, e.y - s.y), 0.01)
                rep.maxElbowDrift = max(rep.maxElbowDrift, Double(abs(e.x - s.x) / arm))
            }
            if let s, let w { rep.maxWristAboveShoulder = max(rep.maxWristAboveShoulder, Double(w.y - s.y) / torso) }
        }
        if let nose = p(.nose) {
            let wy = [p(.leftWrist)?.y, p(.rightWrist)?.y].compactMap { $0 }
            if !wy.isEmpty { rep.maxChinOverHands = max(rep.maxChinOverHands, Double(nose.y - wy.reduce(0, +) / CGFloat(wy.count)) / torso) }
        }
    }
}

struct RepCamView: View {
    /// A partner's name, or nil when you're counting your own reps (phone propped up facing you).
    let who: String?
    let exercise: String
    let weight: Double
    var bodyweight = false
    let range: ClosedRange<Int>
    /// Movement pattern of the exercise, for form cues.
    var pattern = ""
    var onLog: (Int) -> Void
    @StateObject private var cam = RepCamera()
    @State private var offset = 0
    @Environment(\.dismiss) private var dismiss

    private var count: Int { max(0, cam.reps + offset) }
    private var title: String { who.map { "Counting \($0)" } ?? "Counting you" }
    private var status: String {
        if cam.denied { return "Camera access is off. Turn it on in Settings › Lifta." }
        if let j = cam.joint { return "\(j) tracked · full range" }
        return who == nil ? "Prop the phone up and step back so your whole body is in frame" : "Get their whole body in frame"
    }
    private var logLabel: String {
        let load = Bodyweight.label(weight, bodyweight: bodyweight) + (bodyweight && weight == 0 ? "" : " lbs")
        return "Log \(count) reps" + (who.map { " for \($0)" } ?? "") + " · " + load
    }

    var body: some View {
        ZStack {
            CameraPreview(session: cam.session).ignoresSafeArea()
            GeometryReader { g in
                // 720p portrait fills the height; map Vision points the way aspect-fill crops them.
                let h = g.size.height, w = h * 9 / 16, ox = (g.size.width - w) / 2
                ForEach(Array(cam.points.enumerated()), id: \.offset) { _, pt in
                    Circle().fill(.white).overlay(Circle().stroke(Color.blue, lineWidth: 3)).frame(width: 14, height: 14)
                        .position(x: ox + (cam.front ? 1 - pt.x : pt.x) * w, y: (1 - pt.y) * h)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack {
                HStack {
                    circleButton("xmark", "Close camera") { dismiss() }
                    Spacer()
                    (Text(title).foregroundColor(.blue) + Text(" · \(exercise)"))
                        .font(.subheadline.bold()).lineLimit(1)
                        .padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.6), in: Capsule())
                    Spacer()
                    circleButton("arrow.triangle.2.circlepath", "Flip camera") { cam.flip() }
                }
                VStack(spacing: 0) {
                    Text("\(count)").font(.system(size: 120, weight: .heavy).monospacedDigit()).shadow(radius: 12)
                    Text("reps · target \(range.lowerBound)–\(range.upperBound)").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                    if cam.cueRep > 0 {
                        Label(cam.cue ?? "Good rep", systemImage: cam.cue == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.headline).foregroundStyle(cam.cue == nil ? Color.green : Color.yellow)
                            .padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.6), in: Capsule())
                            .padding(.top, 10)
                            .animation(.snappy, value: cam.cueRep)
                    }
                }
                .padding(.top, 30)
                Spacer()
                VStack(spacing: 12) {
                    HStack {
                        Text(status)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if cam.joint != nil { Text("Good lock").bold().foregroundStyle(.green) }
                    }
                    .font(.footnote)
                    HStack(spacing: 8) {
                        Button { offset -= 1 } label: { Text("−1").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 36) }
                        Button { offset += 1 } label: { Text("+1").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 36) }
                        Button { offset = 0; cam.reset() } label: { Text("Reset").frame(maxWidth: .infinity, minHeight: 36) }
                    }
                    .buttonStyle(.bordered).tint(.white)
                    Button { onLog(count); dismiss() } label: {
                        Text(logLabel).font(.headline).frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.borderedProminent).tint(.blue).controlSize(.large)
                }
                .padding(16)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
            }
            .padding(.horizontal, 16)
        }
        .onAppear { cam.setPattern(pattern); if who == nil { cam.flip() }; cam.start() }  // your own reps: front camera, facing you
        .onDisappear { cam.stop() }
    }

    private func circleButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.headline).frame(width: 44, height: 44).background(.black.opacity(0.55), in: Circle())
        }
        .foregroundStyle(.white)
        .accessibilityLabel(label)
    }
}
