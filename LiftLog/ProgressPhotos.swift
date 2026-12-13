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
    @State private var pinchBase: CGFloat = 1
    @Environment(\.modelContext) private var ctx

    /// Photos-app style zoom levels, photos per row.
    static let zoomSteps = [1, 3, 5, 10, 15, 20]

    private var photos: [BodyLog] {
        logs.filter { $0.photo != nil && (filter == "All" || (filter == "Review" ? $0.needsReview : PhotoTag.matches($0.allTags, filter))) }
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
            let review = logs.filter { $0.needsReview && $0.photo != nil }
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
            if mode != .best {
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
            case .compare: CompareView(tag: filter == "All" ? "Front" : filter, photos: photos)
            case .best: BestView(photos: logs.filter { $0.photo != nil }) { detail = $0 }
            }
        }
        .sheet(isPresented: $adding) { AddPhotosSheet() }
        .sheet(isPresented: $linking) { AlbumPickerSheet() }
        .sheet(item: $detail) { PhotoDetailSheet(log: $0) }
    }

    @ViewBuilder private var timeline: some View {
        let cal = Calendar.current
        let days = Dictionary(grouping: photos) { cal.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }
        if days.isEmpty {
            Text(filter == "All" ? "No progress photos yet. Tap Add to take some or bring in old ones." : "No \(filter.lowercased()) photos yet.")
                .foregroundStyle(.secondary).card()
        }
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
                let gap: CGFloat = cols >= 10 ? 1 : cols >= 5 ? 3 : 6
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: cols), spacing: gap) {
                    ForEach(ps) { l in
                        Button { detail = l } label: { Thumb(log: l, compact: cols >= 5, corner: cols >= 10 ? 1 : cols >= 5 ? 4 : 10) }.buttonStyle(.plain)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { v in
                    // Spread fingers: fewer, bigger photos. Pinch in: more per row. One step per ~30% of pinch.
                    let r = v.magnification / pinchBase
                    guard r > 1.3 || r < 0.77, let i = Self.zoomSteps.firstIndex(of: cols) ?? Self.zoomSteps.firstIndex(of: 3) else { return }
                    let j = min(max(i + (r > 1 ? -1 : 1), 0), Self.zoomSteps.count - 1)
                    pinchBase = v.magnification
                    if Self.zoomSteps[j] != cols { withAnimation(.snappy) { cols = Self.zoomSteps[j] } }
                }
                .onEnded { _ in pinchBase = 1 }
        )
    }
}

struct Thumb: View {
    let log: BodyLog
    var label: String? = nil
    /// Small tiles (zoomed out): no text, smaller decode.
    var compact = false
    var corner: CGFloat = 10
    var body: some View {
        Color(.tertiarySystemFill)
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                // ponytail: decodes the full photo per tile; cache thumbnails if zoomed-out scrolling stutters.
                if let d = log.photo, let img = UIImage(data: d)?.preparingThumbnail(of: compact ? CGSize(width: 120, height: 160) : CGSize(width: 300, height: 400)) {
                    Image(uiImage: img).resizable().scaledToFill()
                }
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

struct CompareView: View {
    let tag: String
    let photos: [BodyLog]
    var body: some View {
        let ps = photos.filter { PhotoTag.matches($0.allTags, tag) }.sorted { $0.date < $1.date }
        if let a = ps.first, let b = ps.last, ps.count >= 2 {
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    ForEach([a, b]) { l in
                        VStack(spacing: 4) {
                            Thumb(log: l, label: "")
                            Text(l.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                let days = Int(b.date.timeIntervalSince(a.date) / 86_400)
                Text("\(tag): first vs latest · \(days) days apart").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text("Add at least two \(tag.lowercased()) photos to compare. Pick a muscle above.").foregroundStyle(.secondary).card()
        }
    }
}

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
