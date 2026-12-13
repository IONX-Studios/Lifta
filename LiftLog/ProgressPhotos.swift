import Photos
#if canImport(FoundationModels)
import FoundationModels
#endif
import SwiftData
import SwiftUI

/// Progress photos: by day, filtered by muscle, compare, and a best-of set to share.
struct PhotosView: View {
    enum Mode: String, CaseIterable { case timeline = "Timeline", compare = "Compare", best = "Best" }
    @Query(sort: \BodyLog.date, order: .reverse) private var logs: [BodyLog]
    @Query(filter: #Predicate<Workout> { $0.end != nil }, sort: \Workout.start, order: .reverse) private var workouts: [Workout]
    @State private var mode = Mode.timeline
    @State private var filter = "All"
    @State private var adding = false
    @State private var linking = false
    @State private var detail: BodyLog?
    @AppStorage("photoColumns") private var cols = 3
    @State private var zoom: CGFloat = 1
    @State private var zoomBase: Int?
    @State private var folder: PhotoFolder?
    @Environment(\.modelContext) private var ctx

    /// Photos-app style zoom levels, photos per row.
    static let zoomSteps = [1, 3, 5, 10, 15, 20]

    private var photos: [BodyLog] {
        logs.filter { $0.hasPhoto && (filter == "All" || (filter == "Review" ? $0.needsReview : PhotoTag.matches($0.allTags, filter))) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("View", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                Button { adding = true } label: { Label("Add", systemImage: "plus") }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                Menu {
                    Button { linking = true } label: { Label(AlbumSync.name.map { "Linked: \($0)" } ?? "Link an album…", systemImage: "rectangle.stack.badge.plus") }
                    if AlbumSync.name != nil {
                        Button { Task { await AlbumSync.sync(ctx) } } label: { Label("Check album now", systemImage: "arrow.clockwise") }
                    }
                } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                .accessibilityLabel("Album options")
            }
            if AlbumSync.name == nil || PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited { FindGymPhotosCard() }
            let review = logs.filter { $0.needsReview && $0.hasPhoto }
            if !review.isEmpty && filter != "Review" {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(review.count) new from \(AlbumSync.name ?? "your album")").font(.subheadline.bold())
                        Text("Muscle tags are suggestions. Check them?").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Review") { filter = "Review" }.buttonStyle(.borderedProminent)
                    Button("Looks good") { for l in review { l.needsReview = false }; try? ctx.save() }.buttonStyle(.bordered)
                }
                .card()
            }
            if filter == "Review" {
                HStack {
                    Text("Reviewing new photos. Tap one to fix its tags.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Done") { for l in photos { l.needsReview = false }; try? ctx.save(); filter = "All" }.font(.subheadline.bold())
                }
            }
            if mode == .timeline {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(["All"] + PhotoTag.all, id: \.self) { t in
                            Button { filter = t } label: {
                                Text(t).font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                                    .foregroundStyle(filter == t ? Color.white : Color.primary)
                                    .background(filter == t ? Color.accent : Color(.tertiarySystemFill), in: Capsule())
                            }
                        }
                    }
                }
            }
            switch mode {
            case .timeline: timeline
            case .compare: CompareView(photos: logs.filter(\.hasPhoto))
            case .best: BestView(photos: logs.filter(\.hasPhoto)) { detail = $0 }
            }
        }
        .sheet(isPresented: $adding) { AddPhotosSheet() }
        .sheet(isPresented: $linking) { AlbumPickerSheet() }
        .sheet(item: $detail) { PhotoDetailSheet(log: $0) }
    }

    /// One tile per pose per day: shots of the exact same named pose stack into a folder showing the best one.
    /// Photos without a clear pose stay on their own, even when they show the same muscles.
    static func folders(_ ps: [BodyLog]) -> [[BodyLog]] {
        let groups = Dictionary(grouping: ps) { l in l.pose.flatMap { PhysiquePose.named($0)?.id } ?? "\(l.persistentModelID.hashValue)" }
        return groups.values.map { g in g.sorted { ($0.starred ? 1 : 0, $0.score, $0.date) > ($1.starred ? 1 : 0, $1.score, $1.date) } }
            .sorted { ($0.first?.date ?? .distantPast) > ($1.first?.date ?? .distantPast) }
    }

    @ViewBuilder private var timeline: some View {
        let cal = Calendar.current
        let days = Dictionary(grouping: photos) { cal.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }
        if days.isEmpty {
            Text(filter == "All" ? "No progress photos yet. Tap Add to take some or bring in old ones." : "No \(filter.lowercased()) photos yet.")
                .foregroundStyle(.secondary).card()
        }
        let gap: CGFloat = cols >= 10 ? 1 : cols >= 5 ? 3 : 6
        LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(days, id: \.key) { day, ps in
                let w = workouts.first { cal.isDate($0.start, inSameDayAs: day) }
                let weight = logs.first { $0.weight != nil && cal.isDate($0.date, inSameDayAs: day) }?.weight
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(([day.formatted(date: .abbreviated, time: .omitted)] + [w?.name, weight.map { "\(fmtWeight($0)) lbs" }].compactMap { $0 })
                            .joined(separator: " · ").uppercased())
                        Spacer()
                        Text("\(ps.count)")
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: cols), spacing: gap) {
                        ForEach(Self.folders(ps), id: \.first!.persistentModelID) { g in
                            Button { if g.count == 1 { detail = g[0] } else { folder = PhotoFolder(photos: g) } } label: {
                                Thumb(log: g[0], compact: cols >= 5, corner: cols >= 10 ? 1 : cols >= 5 ? 4 : 10)
                                    .overlay(alignment: .topLeading) {
                                        if g.count > 1 {
                                            Label("\(g.count)", systemImage: "square.stack.fill").font(.system(size: cols >= 10 ? 7 : 10, weight: .bold))
                                                .labelStyle(.titleAndIcon).padding(.horizontal, 4).padding(.vertical, 2)
                                                .background(.black.opacity(0.6), in: Capsule()).padding(cols >= 10 ? 1 : 4)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        // Photos-style zoom: the grid scales live under your fingers and snaps to the nearest size when you let go.
        .scaleEffect(zoom, anchor: .top)
        .contentShape(Rectangle())
        .simultaneousGesture(
            MagnifyGesture(minimumScaleDelta: 0.01)
                .onChanged { v in
                    if zoomBase == nil { zoomBase = cols }
                    let desired = Double(zoomBase ?? cols) / Double(v.magnification)
                    let snap = Self.zoomSteps.min { abs(Foundation.log(Double($0) / desired)) < abs(Foundation.log(Double($1) / desired)) } ?? cols
                    if snap != cols { withAnimation(.snappy(duration: 0.18)) { cols = snap } }
                    zoom = CGFloat(min(max(Double(cols) / desired, 0.75), 1.35))
                }
                .onEnded { _ in
                    zoomBase = nil
                    withAnimation(.spring(duration: 0.25)) { zoom = 1 }
                }
        )
        .sheet(item: $folder) { f in PhotoFolderSheet(folder: f) }
    }
}

struct PhotoFolder: Identifiable {
    let id = UUID()
    let photos: [BodyLog]
}

/// Every shot of one pose from one day.
struct PhotoFolderSheet: View {
    let folder: PhotoFolder
    @State private var detail: BodyLog?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(folder.photos) { l in
                        Button { detail = l } label: { Thumb(log: l) }.buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .navigationTitle(folder.photos.first.map { l in l.pose.flatMap { PhysiquePose.named($0)?.name } ?? l.allTags.first ?? "Photos" } ?? "Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $detail) { PhotoDetailSheet(log: $0) }
        }
    }
}

struct Thumb: View {
    let log: BodyLog
    var label: String? = nil
    /// Small tiles (zoomed out): no text, smaller decode.
    var compact = false
    var corner: CGFloat = 10
    @State var img: UIImage?
    var body: some View {
        Color(.tertiarySystemFill)
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                if let img = img ?? Thumbs.cached(log) { Image(uiImage: img).resizable().scaledToFill() }
            }
            // Decoding happens off the main thread, so switching filters or zooming never waits on images.
            .task(id: log.persistentModelID) {
                img = Thumbs.cached(log)
                if img == nil { img = await Thumbs.load(log) }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner))
            .overlay(alignment: .bottomLeading) {
                if !compact {
                    Text(label ?? log.allTags.joined(separator: "·")).font(.caption2.bold()).lineLimit(2).shadow(radius: 2).padding(5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if log.starred && !compact { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow).shadow(radius: 2).padding(5) }
            }
    }
}

/// First vs latest shot of the same pose, cropped and scaled so your body is the same size in both,
/// with a short overview of what changed.
struct CompareView: View {
    let photos: [BodyLog]
    @Query(sort: \BodyLog.date) private var logs: [BodyLog]
    @Query(sort: \Measurement.date) private var measures: [Measurement]
    @State private var pose: String?
    @State private var aligned: [PersistentIdentifier: UIImage] = [:]
    @State private var ratios: [PersistentIdentifier: Double] = [:]
    @State private var overview: String?

    /// Named poses you've shot on at least two different days.
    private var poses: [PhysiquePose] {
        PhysiquePose.all.filter { p in Set(photos.filter { $0.pose == p.id }.map { Calendar.current.startOfDay(for: $0.date) }).count >= 2 }
    }

    /// Best shot from the first day and from the latest day of a pose.
    private func pair(_ id: String) -> (BodyLog, BodyLog)? {
        let ps = photos.filter { $0.pose == id }
        let cal = Calendar.current
        guard let first = ps.map(\.date).min(), let last = ps.map(\.date).max(), !cal.isDate(first, inSameDayAs: last) else { return nil }
        func best(_ day: Date) -> BodyLog? { ps.filter { cal.isDate($0.date, inSameDayAs: day) }.max { ($0.starred ? 1 : 0, $0.score) < ($1.starred ? 1 : 0, $1.score) } }
        guard let a = best(first), let b = best(last) else { return nil }
        return (a, b)
    }

    var body: some View {
        let options = poses
        let current = pose.flatMap { p in options.first { $0.id == p } } ?? options.first
        VStack(alignment: .leading, spacing: 10) {
            if options.isEmpty {
                Text("Take the same pose on two different days to compare. Compare only matches identical poses, so the change you see is real.")
                    .foregroundStyle(.secondary).card()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(options) { p in
                            Button { pose = p.id } label: {
                                Text(p.name).font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                                    .foregroundStyle(p.id == current?.id ? Color.white : Color.primary)
                                    .background(p.id == current?.id ? Color.accent : Color(.tertiarySystemFill), in: Capsule())
                            }
                        }
                    }
                }
                if let current, let pr = pair(current.id) {
                    let a = pr.0, b = pr.1
                    HStack(spacing: 8) {
                        ForEach([a, b]) { l in
                            VStack(spacing: 4) {
                                Color(.tertiarySystemFill).aspectRatio(3 / 4, contentMode: .fit)
                                    .overlay { if let img = aligned[l.persistentModelID] { Image(uiImage: img).resizable().scaledToFill() } else { ProgressView() } }
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                Text(l.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Label("What changed", systemImage: "sparkles").font(.subheadline.bold())
                        Text(overview ?? "Looking…").font(.subheadline).foregroundStyle(overview == nil ? .secondary : .primary)
                    }
                    .card()
                    .task(id: "\(a.persistentModelID.hashValue)-\(b.persistentModelID.hashValue)") { await prepare(a, b, current) }
                }
            }
        }
    }

    private func prepare(_ a: BodyLog, _ b: BodyLog, _ p: PhysiquePose) async {
        overview = nil
        for l in [a, b] where aligned[l.persistentModelID] == nil {
            guard let d = l.photo else { continue }
            let r = await Task.detached(priority: .userInitiated) { BodyAlign.crop(d) }.value
            if let r { aligned[l.persistentModelID] = r.image; ratios[l.persistentModelID] = r.shoulderToHip }
        }
        let facts = CompareFacts.make(pose: p.name, a: a.date, b: b.date, logs: logs, measures: measures,
                                      ratioA: ratios[a.persistentModelID], ratioB: ratios[b.persistentModelID])
        let o = await CompareFacts.overview(facts)
        if !Task.isCancelled { overview = o }
    }
}

/// Crops a photo around the body so the torso is the same height in every picture.
enum BodyAlign {
    static func crop(_ data: Data) -> (image: UIImage, shoulderToHip: Double?)? {
        guard let ui = UIImage(data: data) else { return nil }
        // Draw upright (and at most 1600 px) first so pose points and pixels agree.
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let size = GymPhoto.fit(ui.size, 1600)
        let up = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in ui.draw(in: CGRect(origin: .zero, size: size)) }
        guard let cg = up.cgImage, let r = PoseEngine.read(cg) else { return (up, nil) }
        let p = r.points
        let shoulders = ["left_shoulder_1_joint", "right_shoulder_1_joint"].compactMap { p[$0] }
        let hips = ["left_upLeg_joint", "right_upLeg_joint"].compactMap { p[$0] }
        guard !shoulders.isEmpty, !hips.isEmpty else { return (up, nil) }
        let W = Double(cg.width), H = Double(cg.height)
        let neck = (shoulders.map { $0[0] }.reduce(0, +) / Double(shoulders.count), shoulders.map { $0[1] }.reduce(0, +) / Double(shoulders.count))
        let hip = (hips.map { $0[0] }.reduce(0, +) / Double(hips.count), hips.map { $0[1] }.reduce(0, +) / Double(hips.count))
        let torso = max((neck.1 - hip.1) * H, 40)
        // Frame: head to about the knees, torso centred a little above the middle, 3:4.
        let h = torso * 3.2, w = h * 0.75
        let cx = (neck.0 + hip.0) / 2 * W, cy = (1 - (neck.1 + hip.1) / 2) * H - torso * 0.3
        let rect = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h).integral
        let out = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800), format: fmt).image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 600, height: 800))
            let k = 600 / w
            up.draw(in: CGRect(x: -rect.minX * k, y: -rect.minY * k, width: W * k, height: H * k))
        }
        let ratio = shoulders.count == 2 && hips.count == 2
            ? abs(shoulders[0][0] - shoulders[1][0]) / max(abs(hips[0][0] - hips[1][0]), 0.01) : nil
        return (out, ratio)
    }
}

/// Measured differences between two photo dates. Code finds the numbers; a language model (when the phone has one)
/// only words them.
enum CompareFacts {
    static func make(pose: String, a: Date, b: Date, logs: [BodyLog], measures: [Measurement], ratioA: Double?, ratioB: Double?) -> [String] {
        var f = ["Pose: \(pose). \(Int(b.timeIntervalSince(a) / 86_400)) days apart."]
        func weight(near d: Date) -> Double? { logs.filter { $0.weight != nil }.min { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) }?.weight }
        if let wa = weight(near: a), let wb = weight(near: b), wa != wb {
            f.append("Bodyweight \(fmtWeight(wa)) → \(fmtWeight(wb)) lbs (\(wb > wa ? "+" : "")\(fmtWeight(wb - wa))).")
        }
        for n in ["Waist", "Arms", "Chest", "Shoulders"] {
            let ms = measures.filter { $0.name == n }
            func near(_ d: Date) -> Double? { ms.min { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) }?.value }
            if let x = near(a), let y = near(b), abs(y - x) >= 0.25 { f.append("\(n) \(fmtWeight(x)) → \(fmtWeight(y)) in.") }
        }
        if let x = ratioA, let y = ratioB, x > 0 {
            let pct = (y - x) / x * 100
            if abs(pct) >= 3 { f.append("Shoulder-to-hip width in the photos \(pct > 0 ? "up" : "down") \(Int(abs(pct).rounded()))% (wider shoulders or a tighter waist).") }
            else { f.append("Shoulder-to-hip shape about the same in the photos.") }
        }
        return f
    }

    static func overview(_ facts: [String]) async -> String {
        let plain = facts.count <= 1 ? facts.joined() + " No big measurable change yet; lighting and pump matter at this range."
            : facts.joined(separator: " ")
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), let text = await AIOverview.write(facts) { return text }
        #endif
        return plain
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
enum AIOverview {
    /// Two or three plain sentences from the measured facts. Never invents numbers.
    static func write(_ facts: [String]) async -> String? {
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        let session = LanguageModelSession(instructions: "You summarize physique progress for a lifter. Use only the facts given. "
            + "Say whether anything changed a lot, in 2–3 short, plain sentences. No advice, no emojis, no made-up numbers.")
        do { return try await session.respond(to: facts.joined(separator: "\n")).content } catch {
            print("AIOverview: \(error)")
            return nil
        }
    }
}
#endif

/// The best shot of every pose and muscle you've photographed. Your ★ wins; otherwise a shot from your latest
/// session replaces the old best if it's close (BestShot), and bests older than 6 weeks drop out.
struct BestView: View {
    let photos: [BodyLog]
    var onTap: (BodyLog) -> Void
    @State private var files: [URL] = []

    private var picks: [(pose: String, log: BodyLog)] {
        guard let newest = photos.map(\.date).max() else { return [] }
        var used = Set<PersistentIdentifier>()
        func pick(_ c: [BodyLog]) -> BodyLog? {
            func best(_ xs: [BodyLog]) -> BodyLog? {
                BestShot.pick(xs.enumerated().map { BestShot.Candidate(index: $0.offset, score: $0.element.score, date: $0.element.date, starred: $0.element.starred) },
                              newest: newest).map { xs[$0] }
            }
            // A photo fills one tile if it can; reuse one only when a pose has nothing else.
            return best(c.filter { !used.contains($0.persistentModelID) }) ?? best(c)
        }
        var out: [(String, BodyLog)] = []
        // Named poses first (photos from videos and the posing guide know their pose).
        for p in PhysiquePose.all {
            if let l = pick(photos.filter { $0.pose == p.id }) { used.insert(l.persistentModelID); out.append((p.name, l)) }
        }
        // Then every view and muscle you've tagged, not just front/side/back.
        for tag in PhotoTag.all where !PhotoTag.groups.keys.contains(tag) || tag == "Back" {
            if ["Front", "Side", "Back"].contains(tag), out.contains(where: { $0.0.hasPrefix(tag) }) { continue }
            let c = photos.filter { ["Front", "Side", "Back"].contains(tag) ? $0.pose == nil && $0.allTags.contains(tag) : $0.allTags.contains(tag) }
            if let l = pick(c) { used.insert(l.persistentModelID); out.append((tag, l)) }
        }
        return out
    }

    var body: some View {
        let p = picks
        let lastDay = photos.map(\.date).max().map { Calendar.current.startOfDay(for: $0) } ?? .distantFuture
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Physique overview · \(p.count) poses").font(.title3.bold())
                Text("Newest shot wins if it's as good. Bests older than 6 weeks drop out. ★ locks one in.").font(.caption).foregroundStyle(.secondary)
            }
            if p.isEmpty { Text("Add some progress photos first.").foregroundStyle(.secondary).card() }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(p, id: \.pose) { x in
                    Button { onTap(x.log) } label: { tile(x.pose, x.log, fresh: x.log.date >= lastDay) }.buttonStyle(.plain)
                }
            }
            if !files.isEmpty {
                ShareLink(items: files) { Label("Share \(files.count) photos", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .task(id: p.map { "\($0.pose)\($0.log.persistentModelID.hashValue)" }.joined()) {
            var out: [URL] = []
            for (i, x) in p.enumerated() {
                guard let d = x.log.photo else { continue }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("Lifta-\(i + 1)-\(x.pose).jpg")
                do { try d.write(to: url); out.append(url) } catch { print("BestView: couldn't write share file: \(error)") }
            }
            files = out
        }
    }

    private func tile(_ pose: String, _ log: BodyLog, fresh: Bool) -> some View {
        Thumb(log: log, label: "", compact: false)
            .overlay(alignment: .topLeading) {
                if fresh {
                    Text("NEW").font(.system(size: 10, weight: .heavy)).foregroundStyle(.black)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Color.green, in: RoundedRectangle(cornerRadius: 6)).padding(5)
                }
            }
            .overlay(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(pose).font(.system(size: 11, weight: .bold)).lineLimit(2)
                    Text(fresh ? "Last workout" : log.date.formatted(.dateTime.month(.abbreviated).day())).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6).padding(.top, 14).padding(.bottom, 5)
                .background(Color.black.opacity(0.55))
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10))
            }
    }
}

struct PhotoDetailSheet: View {
    @Bindable var log: BodyLog
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Form {
                if let d = log.photo, let img = UIImage(data: d) {
                    Section {
                        Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 420).frame(maxWidth: .infinity)
                        ShareLink(item: Image(uiImage: img), preview: SharePreview("Progress photo", image: Image(uiImage: img))) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                Section {
                    Picker(selection: Binding(get: { log.pose ?? "" }, set: { id in
                        log.pose = id.isEmpty ? nil : id
                        // The pose's own tags replace guesses that came with the old pose.
                        if let p = PhysiquePose.named(id) { log.tags = p.tags }
                    })) {
                        Text("Not a set pose").tag("")
                        ForEach(PhysiquePose.all) { p in Text(p.name).tag(p.id) }
                    } label: { Label("Pose", systemImage: "figure.arms.open") }
                } footer: { Text("Wrong pose? Pick the right one. The Best tab uses this.") }
                Section("Shows") {
                    ForEach(PhotoTag.all, id: \.self) { t in
                        Button {
                            var tags = log.allTags
                            if tags.contains(t) { tags.removeAll { $0 == t } } else { tags.append(t) }
                            log.tags = tags
                        } label: {
                            HStack {
                                Text(t).foregroundStyle(.primary)
                                Spacer()
                                if log.allTags.contains(t) { Image(systemName: "checkmark").foregroundStyle(Color.accent) }
                            }
                        }
                    }
                }
                Section {
                    Toggle("Best shot ★", isOn: $log.starred).tint(.yellow)
                    DatePicker("Taken", selection: $log.date, displayedComponents: .date)
                }
                Section {
                    Button("Delete photo", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle(log.date.formatted(date: .abbreviated, time: .omitted))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { log.needsReview = false; try? ctx.save(); dismiss() } } }
            .confirmationDialog("Delete this photo?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete photo", role: .destructive) { ctx.delete(log); try? ctx.save(); dismiss() }
            } message: { Text("It's removed from Lifta for good.") }
        }
    }
}

/// Add photos from any date. They keep the date they were taken and link to a workout only if you trained that day.
struct AddPhotosSheet: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [BodyLog] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PhotoBatch(added: $photos)
                } footer: {
                    Text("Photos keep the date they were taken, so old ones land in the right place. If you trained that day they're linked to that workout; otherwise they're just progress photos.")
                }
                if !photos.isEmpty {
                    Section("Dates") {
                        ForEach(photos) { p in
                            DatePicker(p.allTags.joined(separator: " · "), selection: Binding(get: { p.date }, set: { p.date = $0 }), displayedComponents: .date)
                        }
                    }
                }
            }
            .navigationTitle("Add progress photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { try? ctx.save(); dismiss() } }
            }
        }
    }
}

/// Small cached JPEGs for photo grids. Full photos are only loaded when you open one.
@MainActor enum Thumbs {
    private static let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 600; return c }()

    nonisolated static func make(_ data: Data) -> Data? {
        UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 360, height: 480))?.jpegData(compressionQuality: 0.7)
    }

    private static func key(_ log: BodyLog) -> NSString { "\(log.persistentModelID.hashValue)" as NSString }

    static func cached(_ log: BodyLog) -> UIImage? { cache.object(forKey: key(log)) }

    /// Reads the stored thumbnail and decodes it in the background.
    static func load(_ log: BodyLog) async -> UIImage? {
        if let img = cached(log) { return img }
        let k = key(log)
        let data = log.thumb
        let full = data == nil ? log.photo : nil
        let img = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let d = data ?? full.flatMap(make), let ui = UIImage(data: d) else { return nil }
            return ui.preparingForDisplay() ?? ui
        }.value
        if let img { cache.setObject(img, forKey: k) }
        return img
    }

    /// Gives photos saved by older versions a thumbnail and the hasPhoto flag, a few at a time.
    static func backfill(_ ctx: ModelContext) async {
        let d = FetchDescriptor<BodyLog>(predicate: #Predicate { !$0.hasPhoto })
        let todo = (try? ctx.fetch(d)) ?? []
        for (i, l) in todo.enumerated() {
            if let p = l.photo {
                l.thumb = await Task.detached(priority: .utility) { make(p) }.value
                l.hasPhoto = true
            }
            if i % 20 == 19 { try? ctx.save(); await Task.yield() }
        }
        if !todo.isEmpty { try? ctx.save() }
    }
}

/// Re-reads the pose of every saved photo once whenever the pose rules change, so old photos get the new labels.
/// Only the pose and score change; your tags and stars stay.
@MainActor enum PoseRecheck {
    static let version = 3
    private static let key = "poseRulesVersion"

    static func run(_ ctx: ModelContext) async {
        guard UserDefaults.standard.integer(forKey: key) < version else { return }
        let all = (try? ctx.fetch(FetchDescriptor<BodyLog>(predicate: #Predicate { $0.hasPhoto }))) ?? []
        for (i, l) in all.enumerated() {
            guard let d = l.photo else { continue }
            let r = await Task.detached(priority: .utility) { () -> (String?, Double)? in
                guard let ui = UIImage(data: d) else { return nil }
                let read = VideoFrames.read(ui: ui)
                return (read?.isPose == true ? read?.label : nil, ui.cgImage.map { PoseEngine.stillScore($0, read) } ?? 0)
            }.value
            // Only a clear new reading replaces the old label (guided-video frames keep theirs otherwise).
            // Frames from videos were scored with motion too; keep their score.
            if let r, let pose = r.0 {
                if l.pose != pose { l.pose = pose }
                if l.assetID?.contains("#") != true { l.score = r.1 }
            }
            if i % 10 == 9 { try? ctx.save(); await Task.yield() }
        }
        try? ctx.save()
        UserDefaults.standard.set(version, forKey: key)
    }
}

/// One tap: link the whole photo library and pull in the gym shots.
struct FindGymPhotosCard: View {
    @Environment(\.modelContext) private var ctx
    @State private var busy = false
    @State private var note: String?

    var body: some View {
        let limited = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited
        HStack(spacing: 12) {
            Image(systemName: limited ? "photo.badge.exclamationmark" : "sparkle.magnifyingglass").font(.title2).foregroundStyle(Color.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(limited ? "Lifta only sees some photos" : "Find your gym photos").font(.subheadline.bold())
                Text(note ?? (limited ? "Allow All Photos (Settings › Lifta › Photos › Full Access) and Lifta adds your gym shots automatically from then on."
                              : "Scans your whole library and picks out physique and gym shots of you, then keeps adding new ones. You confirm each one."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if busy { ProgressView() } else if limited {
                Button("Allow all") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("Scan") { Task { await scan() } }.buttonStyle(.borderedProminent)
            }
        }
        .card()
    }

    private func scan() async {
        guard await AlbumSync.authorized() else { note = "Allow photo access in Settings › Lifta › Photos (All Photos)."; return }
        guard !AlbumSync.isRunning else { note = "Already checking your photos. Found ones show up in Review."; return }
        AlbumSync.scanned = 0
        busy = true
        let first = Store.all(Workout.self, ctx).map(\.start).min()
        AlbumSync.link(id: AlbumSync.libraryID, name: "Whole library", importExisting: true,
                       from: first?.addingTimeInterval(-30 * 86_400) ?? Date.now.addingTimeInterval(-365 * 86_400))
        let n = await AlbumSync.sync(ctx)
        busy = false
        note = "Checked \(AlbumSync.scanned) photos, found \(n). New ones are picked up each time you open Lifta."
    }
}
