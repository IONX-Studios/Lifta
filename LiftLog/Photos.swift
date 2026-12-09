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
    var pose: String? = nil
    var assetID: String? = nil
}

extension Store {
    /// Saves photos on their own dates. Links each to a workout from the same day if there is one; never creates a workout.
    @discardableResult
    static func savePhotos(_ ps: [PendingPhoto], workoutStart: Date?, needsReview: Bool = false, _ ctx: ModelContext) -> [BodyLog] {
        let finished = all(Workout.self, ctx).filter { $0.end != nil }
        let out = ps.map { p in
            let b = BodyLog(weight: nil, photo: p.data, tag: p.tags.first ?? "Front")
            b.tags = p.tags
            b.date = p.date
            b.score = p.score
            b.pose = p.pose
            b.assetID = p.assetID
            b.needsReview = needsReview
            b.workoutStart = workoutStart ?? finished.first { Calendar.current.isDate($0.start, inSameDayAs: p.date) }?.start
            ctx.insert(b)
            return b
        }
        try? ctx.save() // right away, so nothing is lost if you leave the app
        return out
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

/// Rows for a Form section: camera, one upload button for photos and videos, and a guided posing video.
/// Everything is saved the moment it's added; `added` lists what was saved here so it can be re-tagged or removed.
struct PhotoBatch: View {
    @Binding var added: [BodyLog]
    var workoutStart: Date? = nil
    var defaultTag = "Front"
    /// Muscles trained that day; video suggestions and the posing guide focus on these.
    var muscles: [String] = []
    var showAdded = true
    @Environment(\.modelContext) private var ctx
    @State private var items: [PhotosPickerItem] = []
    @State private var camera = false
    @State private var posing = false
    /// Picked videos, opened one after another in the frame picker.
    @State private var videos: [PhotosPickerItem] = []
    @State private var video: VideoJob?

    var body: some View {
            if showAdded && !added.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(added) { l in
                            VStack(spacing: 4) {
                                Thumb(log: l, label: l.pose.flatMap { PhysiquePose.named($0)?.name } ?? "").frame(width: 78)
                                TagMenu(tags: Binding(get: { l.allTags }, set: { l.tags = $0 })) {
                                    added.removeAll { $0 === l }
                                    ctx.delete(l)
                                    try? ctx.save()
                                }
                                .frame(width: 78)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Label("Saved as you add them", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary)
            }
            Button { camera = true } label: { Label("Take photos", systemImage: "camera") }
            Button { posing = true } label: { Label("Record a posing video", systemImage: "video.badge.waveform") }
            // Modifiers go on one row only: on a Group they'd attach to every row and the sheets would fight and close.
            PhotosPicker(selection: $items, maxSelectionCount: 30, matching: .any(of: [.images, .videos]), photoLibrary: .shared()) {
                Label("Upload photos & videos", systemImage: "photo.on.rectangle")
            }
        .onChange(of: items) { _, new in
            guard !new.isEmpty else { return }
            Task {
                var ps: [PendingPhoto] = []
                for i in new {
                    if i.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) { videos.append(i); continue }
                    if let d = try? await i.loadTransferable(type: Data.self) {
                        let jpeg = UIImage(data: d)?.jpegData(compressionQuality: 0.7) ?? d
                        let read = UIImage(data: jpeg).flatMap(VideoFrames.read(ui:))
                        ps.append(PendingPhoto(data: jpeg, tags: read.flatMap { $0.rejected == nil && !$0.tags.isEmpty ? $0.tags : nil } ?? [defaultTag],
                                               date: Store.photoDate(d) ?? .now, score: read.map { $0.flex * 0.6 + $0.quality * 0.4 } ?? 0,
                                               pose: read?.label.isEmpty == false ? read?.label : nil, assetID: i.itemIdentifier))
                    }
                }
                save(ps)
                items = []
                nextVideo()
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraView(tag: defaultTag, onSave: { d, t in save([PendingPhoto(data: d, tags: [t])]) }, multiple: true)
        }
        .fullScreenCover(isPresented: $posing) {
            PoseSessionView(poses: PhysiquePose.plan(for: muscles)) { url, windows in
                // Let the camera close before the frame picker opens.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { video = VideoJob(item: nil, url: url, windows: windows, progress: nil) }
            }
        }
        .sheet(item: $video, onDismiss: nextVideo) { job in
            VideoFramesSheet(muscles: muscles, initial: job.item, initialURL: job.url, windows: job.windows, progress: job.progress) { save($0) }
        }
    }

    private func save(_ ps: [PendingPhoto]) {
        guard !ps.isEmpty else { return }
        added += Store.savePhotos(ps, workoutStart: workoutStart, ctx)
    }

    private func nextVideo() {
        guard video == nil, !videos.isEmpty else { return }
        let item = videos.removeFirst()
        video = VideoJob(item: item, url: nil, windows: [], progress: videos.isEmpty ? nil : "\(videos.count) more after this")
    }
}

struct VideoJob: Identifiable {
    let id = UUID()
    let item: PhotosPickerItem?
    let url: URL?
    /// Guided recording: which pose was asked for between which seconds.
    let windows: [PoseWindow]
    let progress: String?
}

struct PoseWindow: Equatable {
    let pose: PhysiquePose
    let from: Double
    let to: Double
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
    /// Small JPEG for instant scrubbing.
    let thumb: Data?
}

struct FrameSuggestion {
    let time: Double
    let tags: [String]
    let score: Double
    let pose: String?
    /// Shows a muscle you trained (or was asked for in a guided video); kept by default.
    let relevant: Bool
}

/// Pick a video (or a guided recording): one suggested frame per pose you hit, or scrub and keep your own.
/// Frames you keep while scrubbing are saved right away. Then offer to delete the library video.
struct VideoFramesSheet: View {
    var muscles: [String] = []
    /// A video already chosen from the media picker.
    var initial: PhotosPickerItem? = nil
    /// A video recorded in LiftLog (temporary file).
    var initialURL: URL? = nil
    var windows: [PoseWindow] = []
    var progress: String? = nil
    var onPick: ([PendingPhoto]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var assetID: String?
    @State private var url: URL?
    @State private var duration = 0.0
    @State private var videoDate = Date.now
    @State private var frames: [FrameInfo] = []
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
    private var chosen: [PendingPhoto] { suggestions.filter { keep.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                if initialURL == nil {
                    Section {
                        PhotosPicker(selection: $item, matching: .videos, photoLibrary: .shared()) {
                            Label(url == nil ? "Choose a video" : "Choose a different video", systemImage: "film")
                        }
                    } footer: {
                        Text("One frame is suggested for every pose you hit\(focus.isEmpty ? "" : ", starting with \(focus.joined(separator: ", "))"). Nothing is uploaded.")
                    }
                }
                if busy { HStack { ProgressView(); Text("Reading your poses…").foregroundStyle(.secondary) } }
                if let message { Text(message).foregroundStyle(.secondary) }
                if !suggestions.isEmpty {
                    Section("Suggested · one per pose") {
                        ForEach($suggestions) { $p in
                            HStack(spacing: 12) {
                                if let img = UIImage(data: p.data) {
                                    Image(uiImage: img).resizable().scaledToFill().frame(width: 66, height: 88).clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(p.pose.flatMap { PhysiquePose.named($0)?.name } ?? "Pose").font(.subheadline.bold())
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
                    Section("Saved from scrubbing") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(kept) { p in
                                    VStack(spacing: 4) {
                                        if let img = UIImage(data: p.data) {
                                            Image(uiImage: img).resizable().scaledToFill().frame(width: 72, height: 96).clipShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                        Text(p.tags.joined(separator: "·")).font(.caption2.bold()).lineLimit(2).frame(width: 72)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(progress.map { "Video · \($0)" } ?? (windows.isEmpty ? "Photos from video" : "Your posing video"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(kept.isEmpty ? "Cancel" : "Done") { cleanUp(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save \(chosen.count)") {
                        onPick(chosen)
                        if assetID != nil { askDelete = true } else { cleanUp(); dismiss() }
                    }
                    .disabled(chosen.isEmpty)
                }
            }
            .alert("Delete the video?", isPresented: $askDelete) {
                Button("Delete video", role: .destructive) { deleteVideo() }
                Button("Keep it", role: .cancel) { cleanUp(); dismiss() }
            } message: {
                Text("Your photos are saved in LiftLog. The video is still in your Photos library.")
            }
            .onChange(of: item) { _, new in if let new { load(new) } }
            .onAppear {
                if let initialURL, url == nil { Task { await analyze(initialURL) } }
                else if item == nil, let initial { item = initial }
            }
        }
    }

    private var scrubber: some View {
        VStack(spacing: 10) {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 340).clipShape(RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: .infinity)
            }
            if let r = nearest?.read, r.rejected == nil, let name = PhysiquePose.named(r.label)?.name {
                Text(name).font(.subheadline.bold())
            }
            GeometryReader { g in
                ZStack(alignment: .bottomLeading) {
                    HStack(spacing: 1) {
                        ForEach(stride(from: 0, to: frames.count, by: max(1, frames.count / 12)).map { $0 }, id: \.self) { i in
                            Group {
                                if let d = frames[i].thumb, let img = UIImage(data: d) { Image(uiImage: img).resizable().scaledToFill() }
                                else { Color(.tertiarySystemFill) }
                            }
                            .frame(minWidth: 0, maxWidth: .infinity).frame(height: 44).clipped()
                        }
                    }
                    ForEach(frames.indices, id: \.self) { i in
                        if let r = frames[i].read, r.rejected == nil, r.flex >= 0.6 {
                            Rectangle().fill(Color.red).frame(width: max(2, g.size.width / CGFloat(max(frames.count, 1))), height: 5)
                                .offset(x: g.size.width * CGFloat(frames[i].time / max(duration, 0.1)))
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in time = min(max(0, Double(v.location.x / g.size.width) * duration), duration) }
                    .onEnded { _ in loadFull() })
            }
            .frame(height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            Slider(value: $time, in: 0...max(duration, 0.1), onEditingChanged: { editing in if !editing { loadFull() } })
            Text("\(fmtTime(Int(time))) of \(fmtTime(Int(duration))) · drag the strip or slider · red = flexing").font(.caption).foregroundStyle(.secondary)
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
        .onChange(of: time) { showCached() }
    }

    private var nearest: FrameInfo? { frames.min { abs($0.time - time) < abs($1.time - time) } }

    /// Instant: the cached small frame nearest the slider.
    private func showCached() {
        guard let f = nearest else { return }
        if let d = f.thumb, let img = UIImage(data: d) { preview = img }
        if let r = f.read, r.rejected == nil, !r.tags.isEmpty { tags = r.tags } else if tags.isEmpty { tags = focus }
    }

    /// Sharp frame once you let go.
    private func loadFull() {
        guard let url else { return }
        let t = time
        Task {
            if let img = await VideoFrames.image(url, at: t, size: 1200), abs(time - t) < 0.01 { preview = img }
        }
    }

    private func keepCurrent() {
        guard let url else { return }
        let t = time, tg = tags, pose = nearest?.read?.label
        Task {
            if let img = await VideoFrames.image(url, at: t, size: 1920), let d = img.jpegData(compressionQuality: 0.75) {
                let p = PendingPhoto(data: d, tags: tg, date: videoDate, score: nearest?.read.map { $0.flex * 0.6 + $0.quality * 0.4 } ?? 0,
                                     pose: pose?.isEmpty == false ? pose : nil, assetID: assetID.map { "\($0)#\(Int(t * 10))" })
                kept.append(p)
                onPick([p]) // saved immediately
            }
        }
    }

    private func load(_ new: PhotosPickerItem) {
        assetID = new.itemIdentifier
        Task {
            busy = true
            message = nil
            defer { busy = false }
            guard let m = try? await new.loadTransferable(type: Movie.self) else { message = "Couldn't open that video."; return }
            if let old = url { try? FileManager.default.removeItem(at: old) }
            await analyze(m.url)
        }
    }

    private func analyze(_ u: URL) async {
        busy = true
        defer { busy = false }
        url = u
        suggestions = []
        let a = await VideoFrames.analyze(u)
        duration = a.duration
        frames = a.frames
        videoDate = a.date ?? .now
        var relevant: Set<UUID> = []
        for s in VideoFrames.suggest(a.frames, focus: focus, windows: windows) {
            if let img = await VideoFrames.image(u, at: s.time, size: 1920), let d = img.jpegData(compressionQuality: 0.75) {
                let p = PendingPhoto(data: d, tags: s.tags, date: videoDate, score: s.score, pose: s.pose,
                                     assetID: assetID.map { "\($0)#\(Int(s.time * 10))" })
                suggestions.append(p)
                if s.relevant { relevant.insert(p.id) }
            }
        }
        keep = relevant
        if suggestions.isEmpty { message = "No clear pose found. Scrub below and keep your own frames." }
        time = 0
        showCached()
    }

    private func cleanUp() {
        if initialURL != nil || assetID != nil, let url { try? FileManager.default.removeItem(at: url) }
    }

    private func deleteVideo() {
        guard let id = assetID else { dismiss(); return }
        cleanUp()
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
    /// Reads poses about 4 times a second (fast pose changes still get caught) and keeps small frames for scrubbing.
    static func analyze(_ url: URL) async -> (duration: Double, frames: [FrameInfo], date: Date?) {
        let asset = AVURLAsset(url: url)
        guard let dur = try? await asset.load(.duration), dur.seconds > 0 else { return (0, [], nil) }
        let date = try? await asset.load(.creationDate)?.load(.dateValue)
        let gen = generator(asset, size: 480)
        let n = min(160, max(12, Int(dur.seconds * 4)))
        let times = (0..<n).map { CMTime(seconds: dur.seconds * (Double($0) + 0.5) / Double(n), preferredTimescale: 600) }
        var out: [FrameInfo] = []
        for await r in gen.images(for: times) {
            switch r {
            case .success(requestedTime: let t, image: let img, actualTime: _):
                out.append(FrameInfo(time: t.seconds, read: read(img), thumb: UIImage(cgImage: img).jpegData(compressionQuality: 0.5)))
            case .failure(requestedTime: let t, error: let e):
                print("VideoFrames: frame at \(t.seconds)s failed: \(e)")
            }
        }
        return (dur.seconds, out.sorted { $0.time < $1.time }, date ?? nil)
    }

    static func image(_ url: URL, at t: Double, size: CGFloat) async -> UIImage? {
        let gen = generator(AVURLAsset(url: url), size: size)
        guard let img = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else { return nil }
        return UIImage(cgImage: img)
    }

    private static func generator(_ asset: AVAsset, size: CGFloat) -> AVAssetImageGenerator {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: size, height: size)
        let tol = CMTime(seconds: 0.08, preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol
        return gen
    }

    /// One frame per distinct pose. Guided videos: the best frame inside each pose's time window.
    static func suggest(_ frames: [FrameInfo], focus: [String], windows: [PoseWindow]) -> [FrameSuggestion] {
        func score(_ r: PoseRead) -> Double { r.flex * 0.5 + r.quality * 0.5 }
        if !windows.isEmpty {
            return windows.compactMap { w in
                let inside = frames.filter { $0.time >= w.from + 0.4 && $0.time <= w.to }
                let ok = inside.filter { $0.read?.rejected == nil && $0.read != nil }
                let match = ok.filter { $0.read?.label == w.pose.id }
                guard let best = (match.isEmpty ? ok : match).max(by: { score($0.read!) < score($1.read!) }) ?? inside.last else { return nil }
                let legs = best.read?.tags.contains("Legs") == true ? ["Legs"] : []
                return FrameSuggestion(time: best.time, tags: w.pose.tags + legs, score: best.read.map(score) ?? 0, pose: w.pose.id, relevant: true)
            }
        }
        var best: [String: (frame: FrameInfo, score: Double)] = [:]
        for (i, f) in frames.enumerated() {
            guard let r = f.read, r.rejected == nil, !r.label.isEmpty else { continue }
            if r.label.contains("-") && r.flex < 0.6 { continue }
            // A pose held across neighbouring frames is less likely to be motion blur.
            let held = [i - 1, i + 1].contains { frames.indices.contains($0) && frames[$0].read?.label == r.label }
            let s = score(r) + (held ? 0.1 : 0)
            if s > (best[r.label]?.score ?? 0) { best[r.label] = (f, s) }
        }
        let want = Set(focus)
        return best.map { label, b in
            let tags = b.frame.read?.tags ?? []
            return FrameSuggestion(time: b.frame.time, tags: tags, score: min(b.score, 1), pose: label,
                                   relevant: want.isEmpty || !want.isDisjoint(with: tags) || !label.contains("-"))
        }
        .sorted { ($0.relevant ? 0 : 1, -$0.score) < ($1.relevant ? 0 : 1, -$1.score) }
        .prefix(8).map { $0 }
    }

    /// Still photo, respecting its orientation.
    static func read(ui: UIImage) -> PoseRead? {
        guard let cg = ui.cgImage else { return nil }
        let o: CGImagePropertyOrientation = switch ui.imageOrientation {
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        default: .up
        }
        return read(cg, orientation: o)
    }

    static func read(_ img: CGImage, orientation: CGImagePropertyOrientation = .up) -> PoseRead? {
        let req = VNDetectHumanBodyPoseRequest()
        do { try VNImageRequestHandler(cgImage: img, orientation: orientation, options: [:]).perform([req]) } catch { print("VideoFrames: pose failed: \(error)"); return nil }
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
