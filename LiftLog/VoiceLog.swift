import AVFoundation
import Speech

/// Hands-free logging: listens on-device while a workout runs and hands each recognised command to `onCommand`.
/// Works with AirPods or the phone nearby. Nothing is sent off the phone.
@MainActor @Observable final class VoiceLog {
    static let shared = VoiceLog()
    private(set) var on = false
    /// What it last heard, for the little status chip.
    private(set) var heard = ""
    private(set) var problem: String?
    @ObservationIgnored var onCommand: (@MainActor (VoiceCommand) -> Void)?

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest? { didSet { feed.request = request } }
    /// The audio tap runs off the main thread; it only reads this.
    private nonisolated let feed = Feed()
    private final class Feed: @unchecked Sendable { var request: SFSpeechAudioBufferRecognitionRequest? }
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// Bumped per recognition task, so late results from an old task are ignored.
    @ObservationIgnored private var generation = 0
    /// While Lifta talks, the mic hears it too; ignore everything until then.
    @ObservationIgnored private var muteUntil = Date.distantPast
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private let speaker = AVSpeechSynthesizer()
    /// Words already acted on in the current recognition task, so one phrase isn't applied twice.
    @ObservationIgnored private var used = 0

    func toggle() { on ? stop() : start() }

    func start() {
        problem = nil
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard status == .authorized else { self.problem = "Speech recognition is off. Turn it on in Settings › Lifta."; return }
                AVAudioApplication.requestRecordPermission { ok in
                    Task { @MainActor in
                        guard ok else { self.problem = "Microphone access is off. Turn it on in Settings › Lifta."; return }
                        self.begin()
                    }
                }
            }
        }
    }

    func stop() {
        on = false
        pending?.cancel()
        heard = ""
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        if engine.isRunning { engine.stop(); engine.inputNode.removeTap(onBus: 0) }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Short spoken confirmation, ducking any music.
    func say(_ text: String) {
        let u = AVSpeechUtterance(string: text)
        u.rate = 0.53
        speaker.stopSpeaking(at: .immediate)
        muteUntil = Date.now.addingTimeInterval(Double(text.count) * 0.075 + 1.2)
        speaker.speak(u)
    }

    private func begin() {
        guard let recognizer, recognizer.isAvailable else { problem = "Voice logging isn't available right now."; return }
        guard recognizer.supportsOnDeviceRecognition else {
            problem = "This iPhone can't recognise speech offline, so voice logging stays off (nothing is sent online)."
            return
        }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .measurement, options: [.allowBluetooth, .defaultToSpeaker, .mixWithOthers, .duckOthers])
            try s.setActive(true)
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            let feed = self.feed
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buf, _ in
                feed.request?.append(buf)
            }
            engine.prepare()
            try engine.start()
            on = true
            listen()
        } catch {
            print("VoiceLog: couldn't start audio: \(error)")
            problem = "Couldn't start the microphone."
            stop()
        }
    }

    /// One recognition task; restarted after each command, on silence, or on errors, for as long as `on`.
    private func listen() {
        guard on, let recognizer else { return }
        task?.cancel()
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = true
        r.contextualStrings = ["set done", "reps", "skip rest", "add set", "undo"]
        request = r
        used = 0
        generation += 1
        let g = generation
        task = recognizer.recognitionTask(with: r) { [weak self] result, error in
            Task { @MainActor in self?.handle(result, error, g) }
        }
    }

    private func handle(_ result: SFSpeechRecognitionResult?, _ error: Error?, _ g: Int) {
        guard on, g == generation else { return }
        if let result {
            let words = result.bestTranscription.segments.map(\.substring)
            if Date.now < muteUntil || speaker.isSpeaking { used = words.count; pending?.cancel(); return }
            let fresh = words.dropFirst(used).joined(separator: " ")
            if !fresh.isEmpty { heard = fresh }
            // Act once the phrase settles (so "8 reps" doesn't fire before "at 185"), or right away when final.
            pending?.cancel()
            if let cmd = VoiceCommand.parse(fresh) {
                let count = words.count, wait: UInt64 = result.isFinal ? 0 : 900_000_000
                pending = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: wait)
                    guard let self, !Task.isCancelled, self.on else { return }
                    self.used = count
                    self.onCommand?(cmd)
                    self.restart()
                }
                return
            }
            if result.isFinal { restart(); return }
        }
        if let error {
            print("VoiceLog: recognition ended: \(error.localizedDescription)")
            restart()
        }
    }

    private func restart() {
        request?.endAudio()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            self?.listen()
        }
    }
}
