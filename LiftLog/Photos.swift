import AVFoundation
import ImageIO
import Photos
import CoreTransferable
import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct PendingPhoto: Identifiable {
    let id = UUID()
    let data: Data
    var tags: [String]
    var date: Date = .now
    var score: Double = 0
}

extension Store {
    /// Saves photos on their own dates. Links each to a workout from the same day if there is one; never creates a workout.
    static func savePhotos(_ ps: [PendingPhoto], workoutStart: Date?, _ ctx: ModelContext) {
        let finished = all(Workout.self, ctx).filter { $0.end != nil }
        for p in ps {
            let b = BodyLog(weight: nil, photo: p.data, tag: p.tags.first ?? "Front")
            b.tags = p.tags
            b.date = p.date
            b.score = p.score
            b.workoutStart = workoutStart ?? finished.first { Calendar.current.isDate($0.start, inSameDayAs: p.date) }?.start
            ctx.insert(b)
        }
    }

    /// When the photo was taken, from its EXIF data.
    nonisolated static func photoDate(_ d: Data) -> Date? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: s)
    }
}

/// Multi-select tag menu for a pending photo.
struct TagMenu: View {
    @Binding var tags: [String]
    var onRemove: (() -> Void)? = nil
    var body: some View {
        Menu {
            ForEach(PhotoTag.all, id: \.self) { t in
                Button { if tags.contains(t) { tags.removeAll { $0 == t } } else { tags.append(t) } } label: {
                    if tags.contains(t) { Label(t, systemImage: "checkmark") } else { Text(t) }
                }
            }
            if let onRemove { Button("Remove", role: .destructive, action: onRemove) }
        } label: {
            Text(tags.isEmpty ? "Tag" : tags.joined(separator: " · ")).font(.caption.bold()).lineLimit(2).multilineTextAlignment(.leading)
        }
    }
}

/// Rows for a Form section: pending photos plus camera (several shots), library (several at once) and video.
struct PhotoBatch: View {
    @Binding var photos: [PendingPhoto]
    var defaultTag = "Front"
    /// Muscles trained that day; video suggestions focus on these.
    var muscles: [String] = []
    @State private var items: [PhotosPickerItem] = []
    @State private var camera = false
    /// Picked videos, opened one after another in the frame picker.
    @State private var videos: [PhotosPickerItem] = []
    @State private var video: VideoJob?

    var body: some View {
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach($photos) { $p in
                            VStack(spacing: 4) {
                                if let img = UIImage(data: p.data) {
                                    Image(uiImage: img).resizable().scaledToFill().frame(width: 78, height: 104).clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                TagMenu(tags: $p.tags) { photos.removeAll { $0.id == p.id } }.frame(width: 78)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Button { camera = true } label: { Label("Take photos", systemImage: "camera") }
            // Modifiers go on one row only: on a Group they'd attach to every row and the sheets would fight and close.
            PhotosPicker(selection: $items, maxSelectionCount: 20, matching: .any(of: [.images, .videos]), photoLibrary: .shared()) {
                Label("Upload photos & videos", systemImage: "photo.on.rectangle")
            }
        .onChange(of: items) { _, new in
            guard !new.isEmpty else { return }
            Task {
                for i in new {
                    if i.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) { videos.append(i); continue }
                    if let d = try? await i.loadTransferable(type: Data.self) {
                        photos.append(PendingPhoto(data: UIImage(data: d)?.jpegData(compressionQuality: 0.7) ?? d, tags: [defaultTag],
                                                   date: Store.photoDate(d) ?? .now))
                    }
                }
                items = []
                nextVideo()
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraView(tag: defaultTag, onSave: { d, t in photos.append(PendingPhoto(data: d, tags: [t])) }, multiple: true)
        }
        .sheet(item: $video, onDismiss: nextVideo) { job in
            VideoFramesSheet(muscles: muscles, initial: job.item, progress: job.progress) { photos += $0 }
        }
    }

    private func nextVideo() {
        guard video == nil, !videos.isEmpty else { return }
        let total = videos.count + (video == nil ? 0 : 1)
        video = VideoJob(item: videos.removeFirst(), progress: total > 1 || !videos.isEmpty ? "\(videos.count) more after this" : nil)
    }
}

struct VideoJob: Identifiable {
    let id = UUID()
    let item: PhotosPickerItem
    let progress: String?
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

struct FrameInfo {
    let time: Double
    let read: PoseRead?
}

/// Pick a video: get the best held pose for each muscle you trained, or scrub and keep your own frames. Then offer to delete the video.
struct VideoFramesSheet: View {
    var muscles: [String] = []
    /// A video already chosen from the media picker.
    var initial: PhotosPickerItem? = nil
    var progress: String? = nil
    var onPick: ([PendingPhoto]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var assetID: String?
    @State private var url: URL?
    @State private var duration = 0.0
    @State private var videoDate = Date.now
    @State private var frames: [FrameInfo] = []
    @State private var thumbs: [UIImage] = []
    @State private var suggestions: [PendingPhoto] = []
    @State private var keep: Set<UUID> = []
    @State private var kept: [PendingPhoto] = []
    @State private var time = 0.0
    @State private var preview: UIImage?
    @State private var tags: [String] = []
    @State private var busy = false
    @State private var message: String?
    @State private var askDelete = false

    private var focus: [String] {
        var out: [String] = []
        for m in muscles.map(PhotoTag.forMuscle) where !out.contains(m) { out.append(m) }
        return out
    }
    private var chosen: [PendingPhoto] { suggestions.filter { keep.contains($0.id) } + kept }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PhotosPicker(selection: $item, matching: .videos, photoLibrary: .shared()) {
                        Label(url == nil ? "Choose a video" : "Choose a different video", systemImage: "film")
                    }
                } footer: {
                    Text(focus.isEmpty ? "Hold each pose for a second or two. Frames are picked on this iPhone; nothing is uploaded."
                         : "Looking for your best held pose for \(focus.joined(separator: ", ")), what you trained. Nothing is uploaded.")
                }
                if busy { HStack { ProgressView(); Text("Reading your poses…").foregroundStyle(.secondary) } }
                if let message { Text(message).foregroundStyle(.secondary) }
                if !suggestions.isEmpty {
                    Section("Suggested · tap ✓ to keep") {
                        ForEach($suggestions) { $p in
                            HStack(spacing: 12) {
                                if let img = UIImage(data: p.data) {
                                    Image(uiImage: img).resizable().scaledToFill().frame(width: 66, height: 88).clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    TagMenu(tags: $p.tags)
                                    Text("Pose score \(Int(p.score * 100))").font(.caption).foregroundStyle(.secondary)
                                }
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
                if url != nil { Section { scrubber } header: { Text("Scrub to pick your own") } }
                if !kept.isEmpty {
                    Section("Your picks") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach($kept) { $p in
                                    VStack(spacing: 4) {
                                        if let img = UIImage(data: p.data) {
                                            Image(uiImage: img).resizable().scaledToFill().frame(width: 72, height: 96).clipShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                        TagMenu(tags: $p.tags) { kept.removeAll { $0.id == p.id } }.frame(width: 72)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(progress.map { "Video · \($0)" } ?? "Photos from video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save \(chosen.count)") {
                        onPick(chosen)
                        if assetID != nil { askDelete = true } else { dismiss() }
                    }
                    .disabled(chosen.isEmpty)
                }
            }
            .alert("Delete the video?", isPresented: $askDelete) {
                Button("Delete video", role: .destructive) { deleteVideo() }
                Button("Keep it", role: .cancel) { dismiss() }
            } message: {
                Text("Your \(chosen.count) photo\(chosen.count == 1 ? " is" : "s are") saved in LiftLog. The video is still in your Photos library.")
            }
            .onChange(of: item) { _, new in if let new { load(new) } }
            .onAppear { if item == nil, let initial { item = initial } }
        }
    }

    private var scrubber: some View {
        VStack(spacing: 10) {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 340).clipShape(RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: .infinity)
            }
            HStack(spacing: 2) {
                ForEach(thumbs.indices, id: \.self) { i in
                    Image(uiImage: thumbs[i]).resizable().scaledToFill().frame(height: 44).frame(minWidth: 0, maxWidth: .infinity).clipped()
                        .onTapGesture { time = duration * (Double(i) + 0.5) / Double(thumbs.count) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .bottom) {
                GeometryReader { g in
                    ForEach(frames.indices, id: \.self) { i in
                        if let r = frames[i].read, r.rejected == nil, r.flex >= 0.6 {
                            Rectangle().fill(Color.red).frame(width: g.size.width / CGFloat(max(frames.count, 1)), height: 5)
                                .offset(x: g.size.width * CGFloat(frames[i].time / max(duration, 0.1)), y: g.size.height - 5)
                        }
                    }
                }
            }
            Slider(value: $time, in: 0...max(duration, 0.1))
            Text("\(fmtTime(Int(time))) of \(fmtTime(Int(duration))) · red marks = held flexes").font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(PhotoTag.all, id: \.self) { t in
                        Button { if tags.contains(t) { tags.removeAll { $0 == t } } else { tags.append(t) } } label: {
                            Text(t).font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                                .foregroundStyle(tags.contains(t) ? Color.white : Color.primary)
                                .background(tags.contains(t) ? Color.red : Color(.tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            Button { keepCurrent() } label: { Label("Keep this frame", systemImage: "plus").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).disabled(preview == nil || tags.isEmpty)
        }
        .task(id: time) {
            try? await Task.sleep(nanoseconds: 120_000_000) // wait for the slider to settle
            guard let url, !Task.isCancelled else { return }
            preview = await VideoFrames.image(url, at: time, size: 1200)
            if let near = frames.min(by: { abs($0.time - time) < abs($1.time - time) })?.read, near.rejected == nil, !near.tags.isEmpty {
                tags = near.tags
            } else if tags.isEmpty { tags = focus }
        }
    }

    private func keepCurrent() {
        guard let url else { return }
        let t = time, tg = tags
        Task {
            if let img = await VideoFrames.image(url, at: t, size: 1920), let d = img.jpegData(compressionQuality: 0.75) {
                kept.append(PendingPhoto(data: d, tags: tg, date: videoDate))
            }
        }
    }

    private func load(_ new: PhotosPickerItem) {
        assetID = new.itemIdentifier
        Task {
            busy = true
            message = nil
            suggestions = []
            defer { busy = false }
            guard let m = try? await new.loadTransferable(type: Movie.self) else { message = "Couldn't open that video."; return }
            if let old = url { try? FileManager.default.removeItem(at: old) }
            url = m.url
            let a = await VideoFrames.analyze(m.url)
            duration = a.duration
            frames = a.frames
            videoDate = a.date ?? .now
            thumbs = await VideoFrames.thumbs(m.url, count: 10)
            for s in VideoFrames.suggest(a.frames, focus: focus) {
                if let img = await VideoFrames.image(m.url, at: s.time, size: 1920), let d = img.jpegData(compressionQuality: 0.75) {
                    suggestions.append(PendingPhoto(data: d, tags: s.tags, date: videoDate, score: s.score))
                }
            }
            keep = Set(suggestions.map(\.id))
            if suggestions.isEmpty { message = "No held flex found for \(focus.isEmpty ? "any muscle" : focus.joined(separator: ", ")). Scrub below and keep your own frames." }
            time = suggestions.isEmpty ? a.duration / 2 : 0
        }
    }

    private func deleteVideo() {
        guard let id = assetID else { dismiss(); return }
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
            guard (status == .authorized || status == .limited), assets.count > 0 else {
                DispatchQueue.main.async {
                    message = "LiftLog can't reach that video. Delete it in the Photos app, or allow full photo access in Settings › LiftLog."
                    askDelete = false
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.deleteAssets(assets) }) { _, error in
                if let error { print("VideoFrames: delete failed: \(error)") } // includes tapping "Don't Allow" in iOS's own prompt
                DispatchQueue.main.async { dismiss() }
            }
        }
    }
}

enum VideoFrames {
    static func analyze(_ url: URL) async -> (duration: Double, frames: [FrameInfo], date: Date?) {
        let asset = AVURLAsset(url: url)
        guard let dur = try? await asset.load(.duration), dur.seconds > 0 else { return (0, [], nil) }
        let date = try? await asset.load(.creationDate)?.load(.dateValue)
        let gen = generator(asset, size: 640)
        let n = min(60, max(10, Int(dur.seconds * 3)))
        var out: [FrameInfo] = []
        for i in 0..<n {
            let t = dur.seconds * (Double(i) + 0.5) / Double(n)
            do {
                let img = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
                out.append(FrameInfo(time: t, read: read(img)))
            } catch { print("VideoFrames: frame at \(t)s failed: \(error)") }
        }
        return (dur.seconds, out, date ?? nil)
    }

    static func image(_ url: URL, at t: Double, size: CGFloat) async -> UIImage? {
        let gen = generator(AVURLAsset(url: url), size: size)
        guard let img = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else { return nil }
        return UIImage(cgImage: img)
    }

    static func thumbs(_ url: URL, count: Int) async -> [UIImage] {
        let asset = AVURLAsset(url: url)
        guard let dur = try? await asset.load(.duration) else { return [] }
        let gen = generator(asset, size: 160)
        var out: [UIImage] = []
        for i in 0..<count {
            if let img = try? await gen.image(at: CMTime(seconds: dur.seconds * (Double(i) + 0.5) / Double(count), preferredTimescale: 600)).image {
                out.append(UIImage(cgImage: img))
            }
        }
        return out
    }

    private static func generator(_ asset: AVAsset, size: CGFloat) -> AVAssetImageGenerator {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: size, height: size)
        let tol = CMTime(seconds: 0.1, preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol
        return gen
    }

    /// Held poses: runs of frames with the same pose. For each wanted tag, the best-held flex that shows it.
    /// One frame can cover several muscles (a front pose shows chest, shoulders and triceps).
    static func suggest(_ frames: [FrameInfo], focus: [String]) -> [(time: Double, tags: [String], score: Double)] {
        var runs: [(from: Int, to: Int)] = []
        var i = 0
        while i < frames.count {
            guard let label = frames[i].read?.label, !label.isEmpty else { i += 1; continue }
            var j = i
            while j + 1 < frames.count, frames[j + 1].read?.label == label { j += 1 }
            runs.append((i, j))
            i = j + 1
        }
        func reads(_ r: (from: Int, to: Int)) -> [PoseRead] { frames[r.from...r.to].compactMap(\.read) }
        func score(_ r: (from: Int, to: Int)) -> Double {
            let rs = reads(r)
            let flex = rs.map(\.flex).reduce(0, +) / Double(rs.count), q = rs.map(\.quality).reduce(0, +) / Double(rs.count)
            return flex * 0.5 + q * 0.3 + min(Double(rs.count) / 4, 1) * 0.2
        }
        let poseTags: Set<String> = ["Front", "Side", "Back"]
        let wanted = focus.isEmpty ? ["Chest", "Shoulders", "Back", "Biceps", "Triceps", "Legs"] : focus
        var picked: [Int: Set<String>] = [:]
        for tag in wanted {
            let ok = runs.indices.filter { k in
                let rs = reads(runs[k])
                return rs.first?.tags.contains(tag) == true && (poseTags.contains(tag) || rs.map(\.flex).reduce(0, +) / Double(rs.count) >= 0.6)
            }
            if let best = ok.max(by: { score(runs[$0]) < score(runs[$1]) }) { picked[best, default: []].insert(tag) }
        }
        return picked.keys.sorted().map { k in
            let r = runs[k]
            // Middle of the hold: least motion blur.
            let mid = frames[(r.from + r.to) / 2]
            return (mid.time, mid.read?.tags ?? Array(picked[k] ?? []), score(r))
        }
        .sorted { $0.score > $1.score }
    }

    static func read(_ img: CGImage) -> PoseRead? {
        let req = VNDetectHumanBodyPoseRequest()
        do { try VNImageRequestHandler(cgImage: img, options: [:]).perform([req]) } catch { print("VideoFrames: pose failed: \(error)"); return nil }
        guard let obs = req.results?.max(by: { $0.confidence < $1.confidence }), let pts = try? obs.recognizedPoints(.all) else { return nil }
        let names: [(VNHumanBodyPoseObservation.JointName, String)] = [
            (.nose, "head_joint"), (.leftEye, "left_eye_joint"), (.rightEye, "right_eye_joint"), (.neck, "neck_1_joint"),
            (.leftShoulder, "left_shoulder_1_joint"), (.rightShoulder, "right_shoulder_1_joint"),
            (.leftElbow, "left_forearm_joint"), (.rightElbow, "right_forearm_joint"),
            (.leftWrist, "left_hand_joint"), (.rightWrist, "right_hand_joint"),
            (.leftHip, "left_upLeg_joint"), (.rightHip, "right_upLeg_joint"),
            (.leftKnee, "left_leg_joint"), (.rightKnee, "right_leg_joint"),
            (.leftAnkle, "left_foot_joint"), (.rightAnkle, "right_foot_joint")]
        var joints: [String: PoseScore.Joint] = [:]
        for (j, key) in names {
            if let p = pts[j], p.confidence > 0.3 { joints[key] = (Double(p.location.x), Double(p.location.y), Double(p.confidence)) }
        }
        return PoseScore.read(joints)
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
