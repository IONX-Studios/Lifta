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
    /// Every photo opens in the same viewer (swipe, Not me, Edit, Compare, Delete), wherever you tap it.
    @State private var viewer: PhotoOpen?
    @AppStorage("photoColumns") private var cols = 3
    @State private var zoom: CGFloat = 1
    @State private var zoomBase: Int?
    @State private var folder: PhotoFolder?
    @State private var reviewing = false
    @State private var selecting = false
    @State private var selected: Set<PersistentIdentifier> = []
    @State private var confirmDelete = false
    @Environment(\.modelContext) private var ctx

    /// Photos-app style zoom levels, photos per row.
    static let zoomSteps = [1, 3, 5, 10, 15, 20]

    private var photos: [BodyLog] {
        logs.filter { $0.hasPhoto && $0.flag == nil && (filter == "All" || PhotoTag.matches($0.allTags, filter)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("View", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                Button { adding = true } label: { Label("Add", systemImage: "plus") }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                Menu {
                    Button { selecting.toggle(); selected = [] } label: { Label(selecting ? "Stop selecting" : "Select photos", systemImage: "checkmark.circle") }
                    Button { linking = true } label: { Label(AlbumSync.name.map { "Linked: \($0)" } ?? "Link an album…", systemImage: "rectangle.stack.badge.plus") }
                    if AlbumSync.name != nil {
                        Button { Task { await AlbumSync.sync(ctx); await PhotoCheck.run(ctx) } } label: { Label("Check album now", systemImage: "arrow.clockwise") }
                    }
                    if AlbumSync.name == "Whole library" {
                        Button { AlbumSync.rescanLibrary(); Task { await AlbumSync.sync(ctx); await PhotoCheck.run(ctx) } } label: {
                            Label("Rescan whole library", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                .accessibilityLabel("Album options")
            }
            if AlbumSync.name == nil || PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited { FindGymPhotosCard() }
            let review = logs.filter { ($0.needsReview || $0.flag != nil) && $0.hasPhoto }
            if !review.isEmpty {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(review.count) to look at").font(.subheadline.bold())
                        let aside = review.filter { $0.flag != nil }.count
                        Text(aside > 0 ? "\(aside) set aside as not you or not a gym shot" : "New finds from \(AlbumSync.name ?? "your photos")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Review") { reviewing = true }.buttonStyle(.borderedProminent)
                }
                .card()
            }
            if selecting {
                HStack {
                    Text(selected.isEmpty ? "Tap photos to select" : "\(selected.count) selected").font(.subheadline.bold())
                    Spacer()
                    Button("All") { selected = Set(photos.map(\.persistentModelID)) }
                    Button("Delete", role: .destructive) { confirmDelete = true }.disabled(selected.isEmpty)
                    Button("Done") { selecting = false; selected = [] }.bold()
                }
                .card()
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
            case .compare: CompareView(photos: logs.filter { $0.hasPhoto && $0.flag == nil })
            case .best: BestView(photos: logs.filter { $0.hasPhoto && $0.flag == nil }) { l, all in viewer = PhotoOpen(photos: all, start: all.firstIndex { $0 === l } ?? 0) }
            }
        }
        .sheet(isPresented: $adding) { AddPhotosSheet() }
        .sheet(isPresented: $reviewing) { ReviewSheet() }
        .confirmationDialog("Delete \(selected.count) photos?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete \(selected.count) photos", role: .destructive) {
                for l in logs where selected.contains(l.persistentModelID) { ctx.delete(l) }
                try? ctx.save()
                selected = []; selecting = false
            }
        } message: { Text("They're removed from Lifta for good. Originals in your Photos library stay.") }
        .sheet(isPresented: $linking) { AlbumPickerSheet() }
        .sheet(item: $viewer) { v in PhotoPager(photos: v.photos, start: v.start) }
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
                            Button {
                                if selecting {
                                    for l in g { if selected.contains(l.persistentModelID) { selected.remove(l.persistentModelID) } else { selected.insert(l.persistentModelID) } }
                                } else if g.count == 1 { let all = photos; viewer = PhotoOpen(photos: all, start: all.firstIndex { $0 === g[0] } ?? 0) } else { folder = PhotoFolder(photos: g) }
                            } label: {
                                Thumb(log: g[0], compact: cols >= 5, corner: cols >= 10 ? 1 : cols >= 5 ? 4 : 10)
                                    .overlay {
                                        if selecting {
                                            let on = g.contains(where: { selected.contains($0.persistentModelID) })
                                            Color.white.opacity(on ? 0.25 : 0).overlay(alignment: .bottomTrailing) { SelectBadge(on: on) }
                                        }
                                    }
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

/// Every shot of one pose from one day: swipe through them, or select and delete.
struct PhotoFolderSheet: View {
    let folder: PhotoFolder
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var paging: PagerStart?
    @State private var selecting = false
    @State private var selected: Set<PersistentIdentifier> = []
    @State private var confirm = false

    /// Live: photos deleted here (or in the pager) drop out right away.
    private var photos: [BodyLog] { folder.photos.filter { !$0.isDeleted && $0.modelContext != nil && $0.flag == nil } }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                    ForEach(Array(photos.enumerated()), id: \.element.persistentModelID) { i, l in
                        Button {
                            if selecting { if selected.contains(l.persistentModelID) { selected.remove(l.persistentModelID) } else { selected.insert(l.persistentModelID) } }
                            else { paging = PagerStart(index: i) }
                        } label: {
                            Thumb(log: l, corner: 2).overlay(alignment: .bottomTrailing) {
                                if selecting { SelectBadge(on: selected.contains(l.persistentModelID)) }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                if photos.isEmpty { Text("Nothing left here.").foregroundStyle(.secondary).padding() }
            }
            .navigationTitle(photos.first.map { l in l.pose.flatMap { PhysiquePose.named($0)?.name } ?? l.allTags.first ?? "Photos" } ?? "Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(selecting ? "Cancel" : "Select") { selecting.toggle(); selected = [] } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    if selecting {
                        Button("Select all") { selected = Set(photos.map(\.persistentModelID)) }
                        Spacer()
                        Button("Delete \(selected.count)", role: .destructive) { confirm = true }.disabled(selected.isEmpty)
                    } else {
                        Button("Delete all \(photos.count)", role: .destructive) { selected = Set(photos.map(\.persistentModelID)); confirm = true }
                    }
                }
            }
            .confirmationDialog("Delete \(selected.count) photos?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Delete \(selected.count)", role: .destructive) {
                    for l in photos where selected.contains(l.persistentModelID) { ctx.delete(l) }
                    try? ctx.save()
                    selected = []; selecting = false
                    if photos.isEmpty { dismiss() }
                }
            } message: { Text("They're removed from Lifta for good.") }
            .sheet(item: $paging) { p in PhotoPager(photos: photos, start: p.index) }
        }
    }
}

/// Photos-app selection mark: empty ring, or a filled blue check.
struct SelectBadge: View {
    let on: Bool
    var body: some View {
        ZStack {
            Circle().fill(on ? Color.blue : Color.black.opacity(0.25)).frame(width: 22, height: 22)
            Circle().stroke(.white, lineWidth: 1.5).frame(width: 22, height: 22)
            if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white) }
        }
        .padding(5)
        .accessibilityLabel(on ? "Selected" : "Not selected")
    }
}

struct PagerStart: Identifiable { let index: Int; var id: Int { index } }

struct PhotoOpen: Identifiable {
    let id = UUID()
    let photos: [BodyLog]
    let start: Int
}

/// Full-screen swipe through photos with one-tap Keep / Not me / Delete. Used by Review and photo groups.
struct PhotoPager: View {
    let photos: [BodyLog]
    var start = 0
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var gone: Set<PersistentIdentifier> = []
    @State private var detail: BodyLog?
    @State private var comparing: BodyLog?

    private var live: [BodyLog] { photos.filter { !gone.contains($0.persistentModelID) && !$0.isDeleted } }

    var body: some View {
        let list = live
        NavigationStack {
            Group {
                if list.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                        Text("All done").font(.headline)
                        Button("Close") { dismiss() }.buttonStyle(.borderedProminent)
                    }
                } else {
                    TabView(selection: $index) {
                        ForEach(Array(list.enumerated()), id: \.element.persistentModelID) { i, l in
                            page(l).tag(i)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                }
            }
            .background(Color.black)
            .navigationTitle(list.isEmpty ? "" : "\(min(index, list.count - 1) + 1) of \(list.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { try? ctx.save(); dismiss() } }
                ToolbarItem(placement: .cancellationAction) {
                    if list.indices.contains(index) { Button { comparing = list[index] } label: { Label("Compare to latest", systemImage: "rectangle.split.2x1") } }
                }
            }
            .sheet(item: $detail) { PhotoDetailSheet(log: $0) }
            .sheet(item: $comparing) { CompareToLatestSheet(log: $0) }
            .onAppear { index = min(start, max(0, photos.count - 1)) }
        }
    }

    private func page(_ l: BodyLog) -> some View {
        VStack(spacing: 10) {
            FullPhoto(log: l).frame(maxHeight: .infinity)
            VStack(spacing: 4) {
                Text(l.pose.flatMap { PhysiquePose.named($0)?.name } ?? l.allTags.joined(separator: " · ")).font(.headline)
                Text(caption(l))
                    .font(.caption).foregroundStyle(l.flag == nil ? Color.secondary : Color.orange)
                if !l.note.isEmpty { Label(l.note, systemImage: "note.text").font(.caption).foregroundStyle(.secondary) }
            }
            .foregroundStyle(.white)
            HStack(spacing: 10) {
                action("Delete", "trash", .red) { ctx.delete(l); done(l) }
                action("Not me", "person.fill.xmark", .orange) { l.flag = "notYou"; l.needsReview = true; done(l) }
                action("Edit", "slider.horizontal.3", .gray) { detail = l }
                if l.needsReview || l.flag != nil {
                    action("Keep", "checkmark", .green) { l.flag = nil; l.needsReview = false; done(l) }
                } else {
                    action(l.starred ? "Unlock" : "Lock best", l.starred ? "star.slash" : "star.fill", .yellow) { l.starred.toggle(); try? ctx.save() }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    private func action(_ t: String, _ icon: String, _ c: Color, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            VStack(spacing: 4) { Image(systemName: icon).font(.title3); Text(t).font(.caption.bold()) }
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(c.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private func caption(_ l: BodyLog) -> String {
        let day = l.date.formatted(date: .abbreviated, time: .omitted)
        switch l.flag {
        case "notYou": return day + " · looks like someone else"
        case "notGym": return day + " · doesn't look like a gym shot"
        default: return day
        }
    }

    /// Acted on: drop it from the pager and stay on the same position (the next photo slides in).
    private func done(_ l: BodyLog) {
        try? ctx.save()
        withAnimation { gone.insert(l.persistentModelID) }
        index = min(index, max(0, live.count - 1))
    }
}

/// The full-size photo, decoded off the main thread.
struct FullPhoto: View {
    let log: BodyLog
    @State private var img: UIImage?
    var body: some View {
        ZStack {
            if let img { Image(uiImage: img).resizable().scaledToFit() } else { ProgressView().tint(.white) }
        }
        .frame(maxWidth: .infinity)
        .task(id: log.persistentModelID) {
            let d = log.photo
            img = await Task.detached(priority: .userInitiated) { d.flatMap(UIImage.init(data:))?.preparingForDisplay() }.value
        }
    }
}

/// New finds and photos set aside, all in one place: grid or swipe, select many, keep or delete in one go.
struct ReviewSheet: View {
    enum Tab: String, CaseIterable { case new = "New", aside = "Set aside" }
    @Query(sort: \BodyLog.date, order: .reverse) private var logs: [BodyLog]
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var tab = Tab.new
    @State private var selecting = false
    @State private var selected: Set<PersistentIdentifier> = []
    @State private var paging: PagerStart?
    @State private var confirm: String?

    private var list: [BodyLog] {
        logs.filter { $0.hasPhoto && (tab == .new ? $0.needsReview && $0.flag == nil : $0.flag != nil) }
    }
    private var targets: [BodyLog] { selecting ? list.filter { selected.contains($0.persistentModelID) } : list }

    var body: some View {
        let items = list
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Show", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { t in
                            Text("\(t.rawValue) · \(count(t))").tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(tab == .new ? "Lifta found these. Swipe through them or select several, then Keep or Delete."
                         : "Set aside because the face didn't match yours or they don't look like gym shots. Keep the ones that are you.")
                        .font(.caption).foregroundStyle(.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.persistentModelID) { i, l in
                            Button {
                                if selecting { if selected.contains(l.persistentModelID) { selected.remove(l.persistentModelID) } else { selected.insert(l.persistentModelID) } }
                                else { paging = PagerStart(index: i) }
                            } label: {
                                Thumb(log: l, label: l.pose.flatMap { PhysiquePose.named($0)?.name } ?? "", compact: true, corner: 2)
                                    .overlay(alignment: .bottomTrailing) { if selecting { SelectBadge(on: selected.contains(l.persistentModelID)) } }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if items.isEmpty { Text("Nothing here.").foregroundStyle(.secondary).padding(.top, 30).frame(maxWidth: .infinity) }
                }
                .padding()
            }
            .navigationTitle("Review photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { try? ctx.save(); dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button(selecting ? "Cancel" : "Select") { selecting.toggle(); selected = [] } }
                ToolbarItemGroup(placement: .bottomBar) {
                    let n = targets.count
                    Button(role: .destructive) { confirm = "delete" } label: { Text(selecting ? "Delete \(n)" : "Delete all") }.disabled(n == 0)
                    Spacer()
                    if tab == .new { Button { setAside(targets) } label: { Text("Not me") }.disabled(n == 0); Spacer() }
                    Button { keep(targets) } label: { Text(selecting ? "Keep \(n)" : "Keep all").bold() }.disabled(n == 0)
                }
            }
            .confirmationDialog("Delete \(targets.count) photos?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
                Button("Delete \(targets.count) photos", role: .destructive) {
                    for l in targets { ctx.delete(l) }
                    try? ctx.save()
                    selected = []; selecting = false
                }
            } message: { Text("Removed from Lifta for good. Originals in your Photos library stay.") }
            .sheet(item: $paging) { p in PhotoPager(photos: items, start: p.index) }
        }
    }

    private func count(_ t: Tab) -> Int {
        logs.filter { $0.hasPhoto && (t == .new ? $0.needsReview && $0.flag == nil : $0.flag != nil) }.count
    }

    private func keep(_ ls: [BodyLog]) {
        for l in ls { l.needsReview = false; l.flag = nil }
        try? ctx.save()
        selected = []; selecting = false
    }

    private func setAside(_ ls: [BodyLog]) {
        for l in ls { l.flag = "notYou" }
        try? ctx.save()
        selected = []; selecting = false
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
                else if !log.note.isEmpty && !compact { Image(systemName: "note.text").font(.caption).foregroundStyle(.white).shadow(radius: 2).padding(5) }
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
    /// Day to compare against (start of day); nil = your oldest day of that pose.
    @State private var before: Date?
    @State private var aligned: [PersistentIdentifier: UIImage] = [:]
    @State private var ratios: [PersistentIdentifier: Double] = [:]
    @State private var overview: String?

    /// Named poses you've shot on at least two different days.
    private var poses: [PhysiquePose] {
        PhysiquePose.all.filter { p in Set(photos.filter { $0.pose == p.id }.map { Calendar.current.startOfDay(for: $0.date) }).count >= 2 }
    }

    private func days(_ id: String) -> [Date] {
        Array(Set(photos.filter { $0.pose == id }.map { Calendar.current.startOfDay(for: $0.date) })).sorted()
    }

    /// Best shot from the "before" day (oldest unless you pick one) and from the latest day of a pose.
    private func pair(_ id: String) -> (BodyLog, BodyLog)? {
        let ps = photos.filter { $0.pose == id }
        let cal = Calendar.current
        guard let oldest = ps.map(\.date).min(), let last = ps.map(\.date).max() else { return nil }
        let first = before.flatMap { b in days(id).contains(b) ? b : nil } ?? oldest
        guard !cal.isDate(first, inSameDayAs: last) else { return nil }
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
                HStack {
                    Menu {
                        ForEach(options) { p in
                            Button { pose = p.id; before = nil } label: { if p.id == current?.id { Label(p.name, systemImage: "checkmark") } else { Text(p.name) } }
                        }
                    } label: {
                        Label(current?.name ?? "Pose", systemImage: "figure.arms.open").font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 8).background(Color.chip, in: Capsule())
                    }
                    Spacer()
                    if let current {
                        let ds = days(current.id)
                        let shown = pair(current.id)?.0.date ?? ds.first ?? .now
                        let fromText = "From " + shown.formatted(date: .abbreviated, time: .omitted)
                        Menu {
                            ForEach(ds.dropLast(), id: \.self) { d in
                                Button(d.formatted(date: .abbreviated, time: .omitted)) { before = d }
                            }
                        } label: {
                            Label(fromText, systemImage: "calendar")
                                .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8).background(Color.chip, in: Capsule())
                        }
                    }
                }
                Text("\(options.count) poses shot on 2+ days. Oldest vs newest by default; pick an earlier day to compare from.")
                    .font(.caption).foregroundStyle(.secondary)
                if let current, let pr = pair(current.id) {
                    let a = pr.0, b = pr.1
                    HStack(spacing: 8) {
                        ForEach([a, b]) { l in
                            VStack(spacing: 4) {
                                Color(.tertiarySystemFill).aspectRatio(3 / 4, contentMode: .fit)
                                    .overlay { if let img = aligned[l.persistentModelID] { Image(uiImage: img).resizable().scaledToFill() } else { ProgressView() } }
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                Text(l.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                                if !l.note.isEmpty { Text(l.note).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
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
        var facts = CompareFacts.make(pose: p.name, a: a.date, b: b.date, logs: logs, measures: measures,
                                      ratioA: ratios[a.persistentModelID], ratioB: ratios[b.persistentModelID])
        // Your photo notes from between the two dates ("3 weeks off", "cutting").
        let notes = logs.filter { !$0.note.isEmpty && $0.date >= Calendar.current.startOfDay(for: a.date) && $0.date <= b.date.addingTimeInterval(86_400) }
        for n in notes.prefix(5) { facts.append("Note from \(n.date.formatted(date: .abbreviated, time: .omitted)): \(n.note)") }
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
    /// The tapped photo and every best shot, so the viewer can swipe through them all.
    var onTap: (BodyLog, [BodyLog]) -> Void
    @State private var files: [URL] = []
    @State private var rechecking = false
    @Environment(\.modelContext) private var ctx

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
                Button { Task { await recheck() } } label: {
                    Label(rechecking ? "Re-checking every photo…" : "Re-check poses and rebuild", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                }
                .disabled(rechecking)
                .padding(.top, 4)
            }
            if p.isEmpty { Text("Add some progress photos first.").foregroundStyle(.secondary).card() }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(p, id: \.pose) { x in
                    Button { onTap(x.log, p.map(\.log)) } label: { tile(x.pose, x.log, fresh: x.log.date >= lastDay) }.buttonStyle(.plain)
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

    /// Reads every photo again with the latest rules and your corrections, then the grid rebuilds itself.
    private func recheck() async {
        rechecking = true
        while PhotoCheck.isRunning { try? await Task.sleep(nanoseconds: 300_000_000) }   // let a running pass finish first
        let all = (try? ctx.fetch(FetchDescriptor<BodyLog>(predicate: #Predicate { $0.hasPhoto }))) ?? []
        for l in all where l.checked >= 1 { l.checked = 1 }   // 1, not 0: dates you set stay as they are
        try? ctx.save()
        await PhotoCheck.run(ctx)
        rechecking = false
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
    @State private var comparing = false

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
                        log.poseByHand = !id.isEmpty
                        // The pose's own tags replace guesses that came with the old pose (bare-leg tags only if it had them).
                        if let p = PhysiquePose.named(id) { log.tags = PoseKNN.tags(for: p, keepingLegsFrom: log.allTags) }
                        save()
                        // Your correction teaches the photos Lifta labelled itself.
                        Task { await PhotoCheck.relabel(ctx) }
                    })) {
                        Text("Not a set pose").tag("")
                        ForEach(PhysiquePose.all) { p in Text(p.name).tag(p.id) }
                    } label: { Label("Pose", systemImage: "figure.arms.open") }
                } footer: { Text(log.poseByHand ? "Set by you. Lifta learns from it and re-checks its own guesses on your other photos." : "Wrong pose? Pick the right one. Lifta learns from your fixes.") }
                Section("Shows") {
                    ForEach(PhotoTag.all, id: \.self) { t in
                        Button {
                            var tags = log.allTags
                            if tags.contains(t) { tags.removeAll { $0 == t } } else { tags.append(t) }
                            log.tags = tags
                            save()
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
                    TextField("e.g. 3 weeks off, start of cut, new lighting", text: $log.note, axis: .vertical)
                } header: { Text("Note") } footer: { Text("Shows on the photo and in Compare, so you remember what was going on.") }
                Section { Button { comparing = true } label: { Label("Compare to latest", systemImage: "rectangle.split.2x1") } }
                if log.flag != nil {
                    Section {
                        Button("This is me, keep it") { log.flag = nil; log.needsReview = false; save() }
                    } footer: { Text(log.flag == "notYou" ? "Set aside: the face didn't match your other photos." : "Set aside: it doesn't look like a gym or physique shot.") }
                } else {
                    Section {
                        Button("Not me", role: .destructive) { log.flag = "notYou"; log.needsReview = true; save(); dismiss() }
                    } footer: { Text("Hides it and teaches Lifta that face isn't yours.") }
                }
                Section {
                    Toggle("Lock as best ★", isOn: $log.starred).tint(.yellow)
                    DatePicker("Taken", selection: $log.date, displayedComponents: .date)
                } footer: {
                    Text("The Best tab picks your best recent shot of each pose by itself. Lock one to keep it there no matter what.")
                }
                Section {
                    Button("Delete photo", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle(log.date.formatted(date: .abbreviated, time: .omitted))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { log.needsReview = false; try? ctx.save(); dismiss() } } }
            .sheet(isPresented: $comparing) { CompareToLatestSheet(log: log) }
            .onChange(of: log.starred) { save() }
            .onChange(of: log.date) { save() }
            .onDisappear { save() }   // closing by swiping down keeps your changes too
            .confirmationDialog("Delete this photo?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete photo", role: .destructive) { ctx.delete(log); try? ctx.save(); dismiss() }
            } message: { Text("It's removed from Lifta for good.") }
        }
    }
    private func save() {
        guard !log.isDeleted else { return }
        do { try ctx.save() } catch { print("PhotoDetailSheet: save failed: \(error)") }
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
        AlbumSync.link(id: AlbumSync.libraryID, name: "Whole library", importExisting: true, from: .distantPast)
        let n = await AlbumSync.sync(ctx)
        busy = false
        note = "Checked \(AlbumSync.scanned) photos, found \(n). New ones are picked up each time you open Lifta."
    }
}

/// One photo next to your latest shot of the same pose (or the same view), body-aligned, with what changed.
struct CompareToLatestSheet: View {
    let log: BodyLog
    @Query(sort: \BodyLog.date) private var logs: [BodyLog]
    @Query(sort: \Measurement.date) private var measures: [Measurement]
    @Environment(\.dismiss) private var dismiss
    @State private var images: [PersistentIdentifier: UIImage] = [:]
    @State private var ratios: [PersistentIdentifier: Double] = [:]
    @State private var overview: String?

    /// Latest other photo of the same pose; else the same first tag. If this one is the latest, the oldest instead.
    private var other: BodyLog? {
        let pool = logs.filter { $0.hasPhoto && $0.flag == nil && $0.persistentModelID != log.persistentModelID && !Calendar.current.isDate($0.date, inSameDayAs: log.date) }
        let same = log.pose.map { p in pool.filter { $0.pose == p } } ?? []
        let c = same.isEmpty ? pool.filter { $0.allTags.first == log.allTags.first } : same
        let newer = c.filter { $0.date > log.date }
        return newer.max { ($0.date, $0.score) < ($1.date, $1.score) } ?? c.min { $0.date < $1.date }
    }

    var body: some View {
        let b = other
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if let b {
                        let pair = [log, b].sorted { $0.date < $1.date }
                        HStack(spacing: 8) {
                            ForEach(pair) { l in
                                VStack(spacing: 4) {
                                    Color(.tertiarySystemFill).aspectRatio(3 / 4, contentMode: .fit)
                                        .overlay { if let img = images[l.persistentModelID] { Image(uiImage: img).resizable().scaledToFill() } else { ProgressView() } }
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                    Text(l.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                                    if !l.note.isEmpty { Text(l.note).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Label("What changed", systemImage: "sparkles").font(.subheadline.bold())
                            Text(overview ?? "Looking…").font(.subheadline)
                        }
                        .card()
                        .task { await prepare(pair[0], pair[1]) }
                    } else {
                        Text("No other photo of this pose on another day yet.").foregroundStyle(.secondary).padding(.top, 40)
                    }
                }
                .padding()
            }
            .navigationTitle(log.pose.flatMap { PhysiquePose.named($0)?.name } ?? "Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func prepare(_ a: BodyLog, _ b: BodyLog) async {
        for l in [a, b] {
            guard let d = l.photo else { continue }
            let r = await Task.detached(priority: .userInitiated) { BodyAlign.crop(d) }.value
            if let r { images[l.persistentModelID] = r.image; ratios[l.persistentModelID] = r.shoulderToHip }
        }
        let name = a.pose.flatMap { PhysiquePose.named($0)?.name } ?? a.allTags.first ?? "Photo"
        var facts = CompareFacts.make(pose: name, a: a.date, b: b.date, logs: logs, measures: measures,
                                      ratioA: ratios[a.persistentModelID], ratioB: ratios[b.persistentModelID])
        for n in logs.filter({ !$0.note.isEmpty && $0.date >= a.date && $0.date <= b.date }).prefix(5) {
            facts.append("Note from \(n.date.formatted(date: .abbreviated, time: .omitted)): \(n.note)")
        }
        overview = await CompareFacts.overview(facts)
    }
}
