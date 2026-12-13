import AVFoundation
import SwiftUI

/// Records video for a guided posing session.
final class VideoRecorder: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    /// Frames for the live posing coach (alongside the recording).
    private let frames = AVCaptureVideoDataOutput()
    private let visionQueue = DispatchQueue(label: "liftlog.recorder.vision")
    private var frameCount = 0
    private var frontOnQueue = true
    /// The latest body read from the camera, a few times a second.
    @Published var live: PoseRead?
    private let queue = DispatchQueue(label: "liftlog.recorder")
    @Published var front = true
    @Published var denied = false
    /// When recording actually began; pose windows are measured from here.
    @Published var startedAt: Date?
    var onFinish: ((URL?) -> Void)?

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async { self.denied = !ok }
            guard ok else { return }
            self.queue.async {
                self.configure()
                if !self.session.isRunning { self.session.startRunning() }
            }
        }
    }

    func flip() {
        front.toggle()
        let f = front
        queue.async { self.frontOnQueue = f; self.configure() }
    }

    func stop() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }

    private func configure() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .high
        for i in session.inputs { session.removeInput(i) }
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: frontOnQueue ? .front : .back),
              let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else {
            print("VideoRecorder: no camera")
            return
        }
        session.addInput(input)
        if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
        if let c = output.connection(with: .video) {
            if c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
            if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = frontOnQueue }
        }
        // Live coaching frames; if this device can't record and analyse at once, recording still works without cues.
        if !session.outputs.contains(frames) {
            frames.alwaysDiscardsLateVideoFrames = true
            frames.setSampleBufferDelegate(self, queue: visionQueue)
            if session.canAddOutput(frames) { session.addOutput(frames) } else { print("VideoRecorder: no live frames on this device") }
        }
    }

    func record() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("posing-\(UUID().uuidString).mov")
        queue.async { self.output.startRecording(to: url, recordingDelegate: self) }
    }

    func finish() { queue.async { if self.output.isRecording { self.output.stopRecording() } } }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frameCount += 1
        guard frameCount % 8 == 0, let px = CMSampleBufferGetImageBuffer(buffer) else { return }   // ~4 reads a second
        let read = PoseEngine.read(px, orientation: frontOnQueue ? .leftMirrored : .right)
        DispatchQueue.main.async { self.live = read }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async { self.startedAt = .now }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        // A "finished" error can still mean the file is fine (e.g. it hit a limit); check what was written.
        let ok = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? (error == nil)
        if let error, !ok { print("VideoRecorder: recording failed: \(error)") }
        DispatchQueue.main.async { self.startedAt = nil; self.onFinish?(ok ? url : nil) }
    }
}

/// Guided posing video: shows each pose with an example and a cue, counts you in, says when to hold, and records it all.
struct PoseSessionView: View {
    let poses: [PhysiquePose]
    var onDone: (URL, [PoseWindow]) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var rec = VideoRecorder()
    @State private var index = 0
    @State private var stage = "Get set"
    @State private var count = 0
    @State private var running = false
    @State private var windows: [PoseWindow] = []
    @State private var task: Task<Void, Never>?
    @State private var voice = true
    @State private var speaker = AVSpeechSynthesizer()
    /// What to fix right now for the pose on screen (nil = looks right).
    @State private var fix: String?
    @State private var lastSpoken = Date.distantPast
    private let setup = 4, hold = 4

    var body: some View {
        ZStack {
            CameraPreview(session: rec.session).ignoresSafeArea()
            if rec.denied {
                Text("Camera access is off. Turn it on in Settings › Lifta › Camera.").padding().background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
            }
            VStack(spacing: 10) {
                HStack {
                    Button { cancel() } label: { Image(systemName: "xmark").frame(width: 40, height: 40).background(.black.opacity(0.45), in: Circle()) }
                    Spacer()
                    Button { voice.toggle() } label: {
                        Image(systemName: voice ? "speaker.wave.2.fill" : "speaker.slash.fill").frame(width: 40, height: 40).background(.black.opacity(0.45), in: Circle())
                    }
                    .accessibilityLabel(voice ? "Voice cues on" : "Voice cues off")
                    Button { rec.flip() } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera").frame(width: 40, height: 40).background(.black.opacity(0.45), in: Circle())
                    }
                    .disabled(running)
                    .accessibilityLabel("Switch camera")
                }
                if poses.indices.contains(index) { card(poses[index]) }
                Spacer()
                if running {
                    Text(count > 0 ? "\(count)" : "").font(.system(size: 96, weight: .heavy).monospacedDigit()).shadow(radius: 12)
                    Text(stage).font(.title2.bold()).shadow(radius: 6)
                }
                if poses.indices.contains(index), rec.live != nil || running {
                    Label(fix ?? "Looks good, hold it", systemImage: fix == nil ? "checkmark.circle.fill" : "arrow.up.circle.fill")
                        .font(.headline).foregroundStyle(fix == nil ? Color.green : Color.yellow)
                        .padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.6), in: Capsule())
                }
                HStack(spacing: 6) {
                    ForEach(poses.indices, id: \.self) { i in
                        Capsule().fill(i < index ? Color.accent : i == index ? Color.white : Color.white.opacity(0.3)).frame(height: 4)
                    }
                }
                Button { running ? finishEarly() : begin() } label: {
                    Text(running ? "Finish now" : "Start · \(poses.count) poses, about \(poses.count * (setup + hold)) s")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                        .background(running ? Color.white.opacity(0.2) : Color.accent, in: RoundedRectangle(cornerRadius: 14))
                }
                .disabled(rec.denied)
                if !running {
                    Text("Prop your phone up about 2 m (6 ft) away so you're in frame from head to knees.").font(.caption).multilineTextAlignment(.center)
                }
            }
            .padding()
            .foregroundStyle(.white)
        }
        .background(Color.black)
        .onAppear {
            rec.start()
            rec.onFinish = { url in
                rec.stop()
                dismiss()
                if let url {
                    if windows.isEmpty { try? FileManager.default.removeItem(at: url) } else { onDone(url, windows) }
                }
            }
        }
        .onDisappear { task?.cancel(); rec.finish(); rec.stop() }
        .onChange(of: rec.live) { _, read in
            guard poses.indices.contains(index) else { fix = nil; return }
            let f = PoseCoach.fix(target: poses[index].id, read: read)
            fix = f
            // Speak a correction at most every 3 s, and only while you're getting set or holding.
            if running, let f, Date.now.timeIntervalSince(lastSpoken) > 3, !speaker.isSpeaking {
                lastSpoken = .now
                say(f)
            }
        }
    }

    private func card(_ p: PhysiquePose) -> some View {
        HStack(alignment: .top, spacing: 12) {
            PoseExample(pose: p.id).frame(width: 70, height: 96)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text("\(index + 1) of \(poses.count) · \(p.name)").font(.headline)
                Text(p.cue).font(.subheadline)
                Text(p.tags.joined(separator: " · ")).font(.caption.bold()).foregroundStyle(Color.accent)
            }
        }
        .padding(12)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
    }

    private func say(_ s: String) {
        guard voice else { return }
        let u = AVSpeechUtterance(string: s)
        u.rate = 0.52
        speaker.stopSpeaking(at: .immediate)
        speaker.speak(u)
    }

    private func begin() {
        running = true
        windows = []
        index = 0
        rec.record()
        task = Task { @MainActor in
            // Wait for the recording to actually start (pose times are measured from it).
            for _ in 0..<40 where rec.startedAt == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
            guard let t0 = rec.startedAt else { running = false; return }
            for (i, p) in poses.enumerated() {
                index = i
                stage = "Get into position"
                say(p.name + ". " + p.cue)
                for n in stride(from: setup, to: 0, by: -1) { count = n; try? await Task.sleep(nanoseconds: 1_000_000_000) }
                if Task.isCancelled { return }
                stage = "Hold it!"
                say("Hold")
                let from = Date.now.timeIntervalSince(t0)
                for n in stride(from: hold, to: 0, by: -1) { count = n; try? await Task.sleep(nanoseconds: 1_000_000_000) }
                if Task.isCancelled { return }
                windows.append(PoseWindow(pose: p, from: from, to: Date.now.timeIntervalSince(t0)))
            }
            count = 0
            stage = "Done"
            say("Done. Nice work.")
            index = poses.count
            rec.finish()
        }
    }

    private func finishEarly() {
        task?.cancel()
        rec.finish()
    }

    private func cancel() {
        task?.cancel()
        windows = []
        if running { rec.finish() } else { dismiss() }
    }
}

/// Stick-figure example of a physique pose, front or side view.
struct PoseExample: View {
    let pose: String

    private static let base: [String: (CGFloat, CGFloat)] = [
        "h": (50, 14), "n": (50, 26), "ls": (36, 30), "rs": (64, 30), "lh": (43, 70), "rh": (57, 70),
        "lk": (42, 100), "rk": (58, 100), "la": (41, 130), "ra": (59, 130),
        "le": (31, 50), "lw": (30, 70), "re": (69, 50), "rw": (70, 70)]
    private static let side: [String: (CGFloat, CGFloat)] = [
        "ls": (48, 30), "rs": (52, 30), "lh": (48, 70), "rh": (52, 70), "lk": (49, 100), "rk": (53, 100), "la": (48, 130), "ra": (52, 130)]
    private static let poses: [String: [String: (CGFloat, CGFloat)]] = [
        "front": [:],
        "front-double": ["le": (20, 30), "lw": (24, 12), "re": (80, 30), "rw": (76, 12)],
        "front-spread": ["le": (22, 46), "lw": (40, 68), "re": (78, 46), "rw": (60, 68)],
        "front-crab": ["le": (26, 46), "lw": (47, 62), "re": (74, 46), "rw": (53, 62)],
        "abs-thigh": ["le": (28, 12), "lw": (45, 10), "re": (72, 12), "rw": (55, 10), "rk": (62, 98), "ra": (66, 128)],
        "side-chest": side.merging(["le": (46, 50), "lw": (66, 48), "re": (58, 50), "rw": (70, 42)]) { $1 },
        "side-triceps": side.merging(["le": (44, 50), "lw": (48, 70), "re": (54, 52), "rw": (52, 74)]) { $1 },
        "side": side.merging(["le": (48, 50), "lw": (48, 70), "re": (52, 50), "rw": (52, 70)]) { $1 },
        "back-double": ["le": (20, 30), "lw": (24, 12), "re": (80, 30), "rw": (76, 12)],
        "back": ["le": (28, 50), "lw": (26, 70), "re": (72, 50), "rw": (74, 70)],
        "back-spread": ["le": (22, 46), "lw": (40, 68), "re": (78, 46), "rw": (60, 68)],
        "back-victory": ["le": (24, 14), "lw": (14, 0), "re": (76, 14), "rw": (86, 0)],
        "front-victory": ["le": (24, 14), "lw": (14, 0), "re": (76, 14), "rw": (86, 0)],
    ]

    var body: some View {
        Canvas { gc, size in
            let j = Self.base.merging(Self.poses[pose] ?? [:]) { $1 }
            let s = min(size.width / 100, size.height / 140), ox = (size.width - 100 * s) / 2
            func pt(_ k: String) -> CGPoint { let v = j[k] ?? (50, 50); return CGPoint(x: ox + v.0 * s, y: v.1 * s) }
            func line(_ a: String, _ b: String) {
                var p = Path(); p.move(to: pt(a)); p.addLine(to: pt(b))
                gc.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 4 * s, lineCap: .round))
            }
            for (a, b) in [("n", "ls"), ("n", "rs"), ("ls", "lh"), ("rs", "rh"), ("lh", "rh"), ("lh", "lk"), ("lk", "la"), ("rh", "rk"), ("rk", "ra"),
                           ("ls", "le"), ("le", "lw"), ("rs", "re"), ("re", "rw"), ("n", "h")] { line(a, b) }
            let h = pt("h")
            gc.fill(Path(ellipseIn: CGRect(x: h.x - 8 * s, y: h.y - 8 * s, width: 16 * s, height: 16 * s)), with: .color(.white))
            if pose.hasPrefix("front") || pose == "abs-thigh" {
                // Face dot so front and back views differ.
                gc.fill(Path(ellipseIn: CGRect(x: h.x - 2 * s, y: h.y - 1 * s, width: 4 * s, height: 4 * s)), with: .color(Color.accent))
            }
            if pose.hasPrefix("side") {
                gc.fill(Path(ellipseIn: CGRect(x: h.x + 4 * s, y: h.y - 1 * s, width: 4 * s, height: 4 * s)), with: .color(Color.accent))
            }
        }
        .accessibilityLabel("Example of the \(PhysiquePose.named(pose)?.name ?? "pose")")
    }
}
