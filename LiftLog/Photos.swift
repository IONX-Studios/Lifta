import AVFoundation
import CoreTransferable
import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct PendingPhoto: Identifiable {
    let id = UUID()
    let data: Data
    var tag: String
}

extension Store {
    static func savePhotos(_ ps: [PendingPhoto], workoutStart: Date?, _ ctx: ModelContext) {
        for p in ps {
            let b = BodyLog(weight: nil, photo: p.data, tag: p.tag)
            b.workoutStart = workoutStart
            ctx.insert(b)
        }
    }
}

/// Rows for a Form section: pending photos plus camera (several shots), library (several at once) and video.
struct PhotoBatch: View {
    @Binding var photos: [PendingPhoto]
    var defaultTag = "Front"
    @State private var items: [PhotosPickerItem] = []
    @State private var camera = false
    @State private var video = false

    var body: some View {
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach($photos) { $p in
                            VStack(spacing: 4) {
                                if let img = UIImage(data: p.data) {
                                    Image(uiImage: img).resizable().scaledToFill().frame(width: 78, height: 104).clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                Menu {
                                    ForEach(PhotoTag.all, id: \.self) { t in Button(t) { p.tag = t } }
                                    Button("Remove", role: .destructive) { photos.removeAll { $0.id == p.id } }
                                } label: {
                                    Text(p.tag).font(.caption.bold())
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Button { camera = true } label: { Label("Take photos", systemImage: "camera") }
            PhotosPicker(selection: $items, maxSelectionCount: 12, matching: .images) { Label("Choose photos", systemImage: "photo.on.rectangle") }
            // Modifiers go on one row only: on a Group they'd attach to every row and the sheets would fight and close.
            Button { video = true } label: { Label("Best frames from a video", systemImage: "film") }
        .onChange(of: items) { _, new in
            guard !new.isEmpty else { return }
            Task {
                for i in new {
                    if let d = try? await i.loadTransferable(type: Data.self) {
                        photos.append(PendingPhoto(data: UIImage(data: d)?.jpegData(compressionQuality: 0.7) ?? d, tag: defaultTag))
                    }
                }
                items = []
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraView(tag: defaultTag, onSave: { d, t in photos.append(PendingPhoto(data: d, tag: t)) }, multiple: true)
        }
        .sheet(isPresented: $video) { VideoFramesSheet { photos += $0 } }
    }
}

struct Movie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { r in
            let dst = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + r.file.pathExtension)
            try FileManager.default.copyItem(at: r.file, to: dst)
            return Movie(url: dst)
        }
    }
}

/// Pick a video; on-device body-pose detection suggests one frame per body part; you confirm.
struct VideoFramesSheet: View {
    var onPick: ([PendingPhoto]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var picks: [PendingPhoto] = []
    @State private var keep: Set<UUID> = []
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PhotosPicker(selection: $item, matching: .videos) { Label(picks.isEmpty ? "Choose a video" : "Choose a different video", systemImage: "film") }
                } footer: {
                    Text("Film yourself turning slowly: front, side, back, then flex. Frames are picked on this iPhone; nothing is uploaded.")
                }
                if busy { HStack { ProgressView(); Text("Finding the best frames…").foregroundStyle(.secondary) } }
                if let message { Text(message).foregroundStyle(.secondary) }
                if !picks.isEmpty {
                    Section("Suggested · tap to keep or drop") {
                        ForEach($picks) { $p in
                            HStack(spacing: 12) {
                                if let img = UIImage(data: p.data) {
                                    Image(uiImage: img).resizable().scaledToFill().frame(width: 66, height: 88).clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                Picker("Body part", selection: $p.tag) { ForEach(PhotoTag.all, id: \.self) { Text($0) } }
                                    .labelsHidden()
                                Spacer()
                                Button {
                                    if keep.contains(p.id) { keep.remove(p.id) } else { keep.insert(p.id) }
                                } label: {
                                    Image(systemName: keep.contains(p.id) ? "checkmark.circle.fill" : "circle").font(.title2)
                                        .foregroundStyle(keep.contains(p.id) ? Color.red : Color.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Frames from video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(keep.count)") { onPick(picks.filter { keep.contains($0.id) }); dismiss() }.disabled(keep.isEmpty)
                }
            }
            .onChange(of: item) { _, new in
                guard let new else { return }
                Task {
                    busy = true
                    message = nil
                    defer { busy = false }
                    guard let m = try? await new.loadTransferable(type: Movie.self) else { message = "Couldn't open that video."; return }
                    picks = await VideoFrames.best(m.url)
                    keep = Set(picks.map(\.id))
                    if picks.isEmpty { message = "No clear body shots found. Try a video with your whole body in frame." }
                    try? FileManager.default.removeItem(at: m.url)
                }
            }
        }
    }
}

enum VideoFrames {
    static func best(_ url: URL) async -> [PendingPhoto] {
        let asset = AVURLAsset(url: url)
        guard let dur = try? await asset.load(.duration), dur.seconds > 0 else { return [] }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1600, height: 1600)
        let n = min(48, max(8, Int(dur.seconds * 2)))
        var best: [String: (score: Double, img: CGImage)] = [:]
        for i in 0..<n {
            let t = CMTime(seconds: dur.seconds * Double(i) / Double(n), preferredTimescale: 600)
            guard let img = try? await gen.image(at: t).image else { continue }
            for (tag, score) in scores(img) where score > (best[tag]?.score ?? 0.25) { best[tag] = (score, img) }
        }
        return PhotoTag.all.compactMap { t in
            best[t].flatMap { UIImage(cgImage: $0.img).jpegData(compressionQuality: 0.7) }.map { PendingPhoto(data: $0, tag: t) }
        }
    }

    /// 0–1 score per photo tag from body-pose landmarks.
    static func scores(_ img: CGImage) -> [String: Double] {
        let req = VNDetectHumanBodyPoseRequest()
        do { try VNImageRequestHandler(cgImage: img).perform([req]) } catch { print("VideoFrames: pose failed: \(error)"); return [:] }
        guard let obs = req.results?.first, let pts = try? obs.recognizedPoints(.all) else { return [:] }
        func c(_ j: VNHumanBodyPoseObservation.JointName) -> Double { Double(pts[j]?.confidence ?? 0) }
        func p(_ j: VNHumanBodyPoseObservation.JointName) -> CGPoint? { pts[j].flatMap { $0.confidence > 0.3 ? $0.location : nil } }
        let shoulders = min(c(.leftShoulder), c(.rightShoulder))
        let hips = min(c(.leftHip), c(.rightHip))
        let face = max(c(.nose), c(.leftEye), c(.rightEye))
        let legs = min(c(.leftKnee), c(.rightKnee), c(.leftAnkle), c(.rightAnkle))
        var width = 0.0, torso = 0.0
        if let a = p(.leftShoulder), let b = p(.rightShoulder) { width = abs(a.x - b.x) }
        if let a = p(.neck), let b = p(.root) { torso = abs(a.y - b.y) }
        let wide = torso > 0 ? min(width / torso, 0.8) / 0.8 : 0 // both shoulders spread = facing toward/away
        let body = shoulders * hips
        var s: [String: Double] = [
            "Front": body * face * wide * legs,
            "Back": body * (1 - face) * wide * legs,
            "Side": torso > 0 ? body * (1 - wide) * legs : 0,
            "Legs": legs * hips,
            "Chest": shoulders * face * wide * (1 - legs * 0.6),
            "Shoulders": shoulders * wide * (1 - legs * 0.6),
        ]
        if let lw = p(.leftWrist), let rw = p(.rightWrist), let ls = p(.leftShoulder), let rs = p(.rightShoulder) {
            let flexing = lw.y > ls.y && rw.y > rs.y // Vision's y points up: wrists above shoulders
            s["Arms"] = shoulders * min(c(.leftElbow), c(.rightElbow)) * (flexing ? 1 : 0.3)
        }
        return s
    }
}

/// Simple body outline with one muscle highlighted.
struct MusclePic: View {
    let muscle: String
    var body: some View {
        Canvas { gc, size in
            let s = min(size.width / 60, size.height / 80)
            let ox = (size.width - 60 * s) / 2
            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rad: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: ox + x * s, y: y * s, width: w * s, height: h * s), cornerRadius: rad * s)
            }
            let base = GraphicsContext.Shading.color(.gray.opacity(0.35))
            let hi = GraphicsContext.Shading.color(Color.muscle(muscle))
            gc.fill(Path(ellipseIn: CGRect(x: ox + 24 * s, y: 0, width: 12 * s, height: 12 * s)), with: base)
            gc.fill(r(16, 14, 28, 30, 6), with: base)
            gc.fill(r(6, 15, 8, 26, 4), with: base)
            gc.fill(r(46, 15, 8, 26, 4), with: base)
            gc.fill(r(18, 45, 11, 34, 5), with: base)
            gc.fill(r(31, 45, 11, 34, 5), with: base)
            switch muscle {
            case "Chest": gc.fill(r(18, 16, 24, 11, 4), with: hi)
            case "Back": gc.fill(r(17, 15, 26, 25, 5), with: hi)
            case "Shoulders":
                gc.fill(Path(ellipseIn: CGRect(x: ox + 5 * s, y: 12 * s, width: 11 * s, height: 10 * s)), with: hi)
                gc.fill(Path(ellipseIn: CGRect(x: ox + 44 * s, y: 12 * s, width: 11 * s, height: 10 * s)), with: hi)
            case "Triceps", "Biceps":
                gc.fill(r(6, 19, 8, 12, 4), with: hi)
                gc.fill(r(46, 19, 8, 12, 4), with: hi)
            case "Quads", "Hamstrings":
                gc.fill(r(18, 47, 11, 18, 5), with: hi)
                gc.fill(r(31, 47, 11, 18, 5), with: hi)
            default: gc.fill(r(16, 14, 28, 30, 6), with: hi)
            }
        }
        .frame(width: 44, height: 58)
        .accessibilityHidden(true)
    }
}
