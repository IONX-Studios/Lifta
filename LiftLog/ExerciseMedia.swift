import AVKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Real demo photos and videos for an exercise, from wger.de (openly licensed; the credit is shown with each).
/// Built by tools/exercise-media.py into ExerciseMedia.json. Exercises without one fall back to your own clips or the figure.
struct ExerciseMedia: Decodable {
    struct Item: Decodable, Hashable { let url: URL; let credit: String }
    let images: [Item]
    let videos: [Item]

    static let all: [String: ExerciseMedia] = {
        guard let url = Bundle.main.url(forResource: "ExerciseMedia", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { print("ExerciseMedia: file missing"); return [:] }
        do { return try JSONDecoder().decode([String: ExerciseMedia].self, from: data) } catch {
            print("ExerciseMedia: couldn't read: \(error)")
            return [:]
        }
    }()

    static func of(_ name: String) -> ExerciseMedia? { all[name].flatMap { $0.images.isEmpty && $0.videos.isEmpty ? nil : $0 } }
}

/// Your own clips of an exercise, kept in the app (Documents/ExerciseClips/<exercise>/).
enum ExerciseClips {
    static func folder(_ exercise: String) -> URL {
        let safe = exercise.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let u = URL.documentsDirectory.appendingPathComponent("ExerciseClips", isDirectory: true).appendingPathComponent(safe, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Newest first.
    static func list(_ exercise: String) -> [URL] {
        let keys: [URLResourceKey] = [.creationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(exercise), includingPropertiesForKeys: keys)) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: Set(keys)).creationDate) ?? .distantPast }
        return files.filter { ["mov", "mp4", "m4v"].contains($0.pathExtension.lowercased()) }.sorted { date($0) > date($1) }
    }

    @discardableResult
    static func add(_ file: URL, to exercise: String) -> URL? {
        let dst = folder(exercise).appendingPathComponent(UUID().uuidString + "." + (file.pathExtension.isEmpty ? "mov" : file.pathExtension))
        do { try FileManager.default.moveItem(at: file, to: dst); return dst } catch {
            print("ExerciseClips: couldn't save clip: \(error)")
            return nil
        }
    }

    static func delete(_ url: URL) {
        do { try FileManager.default.removeItem(at: url) } catch { print("ExerciseClips: couldn't delete: \(error)") }
    }
}

/// Muted, looping video, like a GIF.
struct LoopingVideo: View {
    let url: URL
    @State private var player: AVPlayer?
    @State private var token: NSObjectProtocol?

    var body: some View {
        VideoPlayer(player: player)
            .onAppear {
                let p = AVPlayer(url: url)
                p.isMuted = true
                p.actionAtItemEnd = .none
                token = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { _ in
                    p.seek(to: .zero); p.play()
                }
                player = p
                p.play()
            }
            .onDisappear {
                player?.pause()
                if let token { NotificationCenter.default.removeObserver(token) }
            }
    }
}

/// Top of an exercise's page: the real demo, or your clips (your clip becomes the showcase once you record one).
struct ExerciseMediaView: View {
    let exercise: Exercise
    enum Tab: String { case demo = "Demo", clips = "Your clips" }
    @State private var tab = Tab.demo
    @State private var clips: [URL] = []
    @State private var picking: PhotosPickerItem?
    @State private var recording = false
    @State private var note: String?

    var body: some View {
        let media = ExerciseMedia.of(exercise.name)
        VStack(alignment: .leading, spacing: 10) {
            Picker("Show", selection: $tab) {
                Text("Demo").tag(Tab.demo)
                Text(clips.isEmpty ? "Your clips" : "Your clips (\(clips.count))").tag(Tab.clips)
            }
            .pickerStyle(.segmented)
            Group {
                switch tab {
                case .demo:
                    if let media { demo(media) } else {
                        VStack(spacing: 6) {
                            Figure(pattern: exercise.pattern).frame(height: 180)
                            Text("No demo video for this one yet. Record yours under Your clips.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                case .clips: clipsView
                }
            }
            .frame(height: 240)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
        .onAppear {
            clips = ExerciseClips.list(exercise.name)
            if !clips.isEmpty || media == nil { tab = clips.isEmpty ? .demo : .clips }
        }
        .onChange(of: picking) { _, item in
            guard let item else { return }
            note = "Adding clip…"
            Task {
                if let m = try? await item.loadTransferable(type: Movie.self), ExerciseClips.add(m.url, to: exercise.name) != nil {
                    note = nil
                } else { note = "Couldn't add that video." }
                clips = ExerciseClips.list(exercise.name)
                tab = .clips
                picking = nil
            }
        }
        .fullScreenCover(isPresented: $recording) {
            VideoCapture { url in
                if let url { ExerciseClips.add(url, to: exercise.name) }
                clips = ExerciseClips.list(exercise.name)
                tab = .clips
            }
            .ignoresSafeArea()
        }
    }

    private func demo(_ m: ExerciseMedia) -> some View {
        let items = m.videos + m.images
        return TabView {
            ForEach(items, id: \.self) { it in
                ZStack(alignment: .bottomLeading) {
                    if m.videos.contains(it) {
                        LoopingVideo(url: it.url)
                    } else {
                        AsyncImage(url: it.url) { phase in
                            switch phase {
                            case .success(let img): img.resizable().scaledToFit()
                            case .failure: Label("Couldn't load the photo. Check your connection.", systemImage: "wifi.slash").font(.caption)
                            default: ProgressView()
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.white)
                    }
                    Text(it.credit).font(.system(size: 9)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(.black.opacity(0.55), in: Capsule()).padding(6)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .tabViewStyle(.page(indexDisplayMode: items.count > 1 ? .always : .never))
    }

    @ViewBuilder private var clipsView: some View {
        VStack(spacing: 8) {
            if clips.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "video.badge.plus").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Record yourself doing \(exercise.name). Your best clip shows here first, and you can send it to friends.")
                        .font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TabView {
                    ForEach(clips, id: \.self) { u in
                        LoopingVideo(url: u)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(alignment: .topTrailing) {
                                HStack(spacing: 8) {
                                    ShareLink(item: u) { Image(systemName: "square.and.arrow.up").padding(8).background(.black.opacity(0.55), in: Circle()) }
                                        .accessibilityLabel("Send clip")
                                    Button { ExerciseClips.delete(u); clips = ExerciseClips.list(exercise.name) } label: {
                                        Image(systemName: "trash").padding(8).background(.black.opacity(0.55), in: Circle())
                                    }
                                    .accessibilityLabel("Delete clip")
                                }
                                .foregroundStyle(.white).padding(8)
                            }
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: clips.count > 1 ? .always : .never))
            }
            HStack(spacing: 8) {
                Button { recording = true } label: { Label("Record", systemImage: "record.circle").frame(maxWidth: .infinity) }
                    .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                PhotosPicker(selection: $picking, matching: .videos) { Label("Add from Photos", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.bordered)
        }
    }
}

/// The system camera in video mode. Hands back the recorded file (or nil if cancelled).
struct VideoCapture: UIViewControllerRepresentable {
    var onDone: (URL?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.mediaTypes = [UTType.movie.identifier]
        c.cameraCaptureMode = .video
        c.videoMaximumDuration = 60
        c.videoQuality = .typeHigh
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: VideoCapture
        init(_ p: VideoCapture) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            var out: URL?
            if let u = info[.mediaURL] as? URL {
                // The picker's file is temporary; copy it somewhere we own first.
                let dst = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + u.pathExtension)
                do { try FileManager.default.copyItem(at: u, to: dst); out = dst } catch { print("VideoCapture: copy failed: \(error)") }
            }
            parent.onDone(out)
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.onDone(nil); parent.dismiss() }
    }
}
