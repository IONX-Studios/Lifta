import AVFoundation
import Photos
import SwiftData
import SwiftUI
import Vision

/// A linked Photos album: new photos and videos in it are imported when LiftLog opens, with suggested tags to review.
@MainActor enum AlbumSync {
    static let idKey = "albumID", nameKey = "albumName", syncedKey = "albumSyncedThrough"
    /// Linking the whole library instead of one album: only photos that pass GymPhoto are imported.
    static let libraryID = "library"
    /// Photos checked per launch in library mode, so the app stays responsive; the rest continue next time.
    static let libraryBatch = 400
    static var name: String? { UserDefaults.standard.string(forKey: nameKey) }
    private static var running = false
    /// Set to stop a running import early (e.g. you linked a different album).
    static var stopRequested = false
    /// Photos looked at so far in this session (for the progress text).
    static var scanned = 0
    static var isRunning: Bool { running }

    static func authorized() async -> Bool {
        let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return s == .authorized || s == .limited
    }

    static func albums() -> [(id: String, name: String)] {
        var out: [(String, String)] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil).enumerateObjects { c, _, _ in
            out.append((c.localIdentifier, c.localizedTitle ?? "Album"))
        }
        return out.sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    static func link(id: String, name: String, importExisting: Bool, from start: Date? = nil) {
        let d = UserDefaults.standard
        d.set(id, forKey: idKey)
        d.set(name, forKey: nameKey)
        d.set(importExisting ? (start.map { max($0.timeIntervalSince1970, 0) } ?? 0) : Date.now.timeIntervalSince1970, forKey: syncedKey)
    }

    /// With All Photos allowed and nothing linked yet, scan the whole library for gym shots automatically
    /// (from a month before your first workout). Found photos still wait in Review for you to confirm.
    static func autoLink(_ ctx: ModelContext) {
        guard UserDefaults.standard.string(forKey: idKey) == nil, !UserDefaults.standard.bool(forKey: "albumAutoOff"),
              PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }
        link(id: libraryID, name: "Whole library", importExisting: true, from: .distantPast)
    }

    /// Stops any running import and waits for it to finish, so a newly linked album starts cleanly.
    static func stopAndWait() async {
        stopRequested = true
        while running { try? await Task.sleep(nanoseconds: 150_000_000) }
        stopRequested = false
    }

    /// Start the whole-library scan over from your oldest photo (photos already in Lifta are skipped).
    static func rescanLibrary() {
        link(id: libraryID, name: "Whole library", importExisting: true, from: .distantPast)
    }

    static func unlink() {
        UserDefaults.standard.set(true, forKey: "albumAutoOff")   // you turned it off; don't relink on your behalf
        for k in [idKey, nameKey, syncedKey] { UserDefaults.standard.removeObject(forKey: k) }
    }

    /// Creates an album named "Lifta Progress" and returns its id.
    static func createAlbum() async -> String? {
        final class Box: @unchecked Sendable { var id: String? }
        let box = Box()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                box.id = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: "Lifta Progress").placeholderForCreatedAssetCollection.localIdentifier
            }
        } catch { print("AlbumSync: create album failed: \(error)") }
        return box.id
    }

    /// Imports anything new in the linked album. Returns how many photos were added.
    @discardableResult
    static func sync(_ ctx: ModelContext) async -> Int {
        let d = UserDefaults.standard
        guard !running, let id = d.string(forKey: idKey) else { return 0 }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let library = id == libraryID
        guard status == .authorized || status == .limited else { return 0 }
        // Older versions only scanned from a month before your first workout; go back over the whole library once.
        if library, !d.bool(forKey: "libraryFullScan") { d.set(0, forKey: syncedKey); d.set(true, forKey: "libraryFullScan") }
        let album = library ? nil : PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
        guard library || album != nil else { return 0 }
        running = true
        defer { running = false }
        let have = Set(Store.all(BodyLog.self, ctx).compactMap(\.assetID).map { String($0.split(separator: "#").first ?? "") })
        let workouts = Store.all(Workout.self, ctx).filter { $0.end != nil }
        // Your face, from photos you kept: library finds of someone else are skipped.
        let faces = PhotoCheck.Faces(Store.all(BodyLog.self, ctx))
        var added = 0
        // The whole library goes a batch at a time until it's done (or you leave the app).
        while true {
        let since = Date(timeIntervalSince1970: d.double(forKey: syncedKey))
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var assets: [PHAsset] = []
        if let album {
            opts.predicate = NSPredicate(format: "creationDate > %@", since as NSDate)
            PHAsset.fetchAssets(in: album, options: opts).enumerateObjects { a, _, _ in assets.append(a) }
        } else {
            // Whole library: photos only, no screenshots, a batch at a time.
            opts.predicate = NSPredicate(format: "creationDate > %@ AND (mediaSubtypes & %d) == 0", since as NSDate, PHAssetMediaSubtype.photoScreenshot.rawValue)
            opts.fetchLimit = libraryBatch
            PHAsset.fetchAssets(with: .image, options: opts).enumerateObjects { a, _, _ in assets.append(a) }
        }
        for a in assets {
            if stopRequested || d.string(forKey: idKey) != id { break }
            defer { if let c = a.creationDate { d.set(c.timeIntervalSince1970, forKey: syncedKey) } }
            guard !have.contains(a.localIdentifier) else { continue }
            let date = a.creationDate ?? .now
            let trained = workouts.first { Calendar.current.isDate($0.start, inSameDayAs: date) }?.sortedEntries.map { PhotoTag.forMuscle($0.muscle) } ?? []
            if library {
                // Check a small copy first (fast); only gym photos of you get loaded in full.
                guard let small = await smallImage(a), let cg = PhotoCheck.upright(small, maxSide: 768) else { continue }
                guard let found = await Task.detached(priority: .utility, operation: { GymPhoto.check(cg) }).value else { continue }
                let r = found.read
                if let f = found.face.flatMap(PhotoCheck.decode), faces.isStranger(f) { continue }
                guard let data = await imageData(a) else { continue }
                // Resize, score and thumbnail off the main thread so the app stays smooth while it scans.
                guard let ready = await Task.detached(priority: .utility, operation: { () -> PendingPhoto? in
                    guard let ui = UIImage(data: data),
                          let jpeg = ui.preparingThumbnail(of: GymPhoto.fit(ui.size, 2048))?.jpegData(compressionQuality: 0.7) ?? ui.jpegData(compressionQuality: 0.7)
                    else { return nil }
                    return PendingPhoto(data: jpeg, tags: r.tags, date: date, score: PhotoCheck.upright(ui).map { PoseEngine.stillScore($0, r) } ?? 0,
                                        pose: r.label, thumb: Thumbs.make(jpeg))
                }).value else { continue }
                var p = ready
                p.assetID = a.localIdentifier
                Store.savePhotos([p], workoutStart: nil, needsReview: true, ctx)
                added += 1
            } else if a.mediaType == .image, let data = await imageData(a), let ui = UIImage(data: data) {
                let small = ui.size.width > 2048 || ui.size.height > 2048
                    ? ui.preparingThumbnail(of: CGSize(width: ui.size.width * 2048 / max(ui.size.width, ui.size.height),
                                                       height: ui.size.height * 2048 / max(ui.size.width, ui.size.height))) ?? ui : ui
                guard let jpeg = small.jpegData(compressionQuality: 0.7) else { continue }
                let r = PhotoCheck.upright(ui).flatMap { PhotoCheck.read($0).read }
                let tags = r.flatMap { $0.rejected == nil && !$0.tags.isEmpty ? $0.tags : nil } ?? ["Front"]
                Store.savePhotos([PendingPhoto(data: jpeg, tags: tags, date: date, score: ui.cgImage.map { PoseEngine.stillScore($0, r) } ?? 0,
                                               pose: r?.label.isEmpty == false ? r?.label : nil, assetID: a.localIdentifier)],
                                 workoutStart: nil, needsReview: true, ctx)
                added += 1
            } else if a.mediaType == .video, let url = await videoURL(a) {
                let an = await VideoFrames.analyze(url)
                var ps: [PendingPhoto] = []
                for s in VideoFrames.suggest(an.frames, focus: trained, windows: []) where s.relevant {
                    if let img = await VideoFrames.image(url, at: s.time, size: 1920), let jpeg = img.jpegData(compressionQuality: 0.75) {
                        ps.append(PendingPhoto(data: jpeg, tags: s.tags, date: date, score: s.score, pose: s.pose,
                                               assetID: "\(a.localIdentifier)#\(Int(s.time * 10))"))
                    }
                }
                if ps.isEmpty {
                    // Remember the video even with no clear pose, so it isn't read again every launch.
                    print("AlbumSync: no clear pose in video \(a.localIdentifier)")
                }
                Store.savePhotos(ps, workoutStart: nil, needsReview: true, ctx)
                added += ps.count
            }
        }
        scanned += assets.count
        if !library || assets.count < libraryBatch || stopRequested || d.string(forKey: idKey) != id { break }
        await Task.yield()
        }
        return added
    }

    private static func imageData(_ a: PHAsset) async -> Data? {
        await withCheckedContinuation { c in
            let o = PHImageRequestOptions()
            o.isNetworkAccessAllowed = true
            o.deliveryMode = .highQualityFormat
            o.version = .current
            PHImageManager.default().requestImageDataAndOrientation(for: a, options: o) { data, _, _, _ in c.resume(returning: data) }
        }
    }

    private static func smallImage(_ a: PHAsset) async -> UIImage? {
        await withCheckedContinuation { c in
            let o = PHImageRequestOptions()
            o.isNetworkAccessAllowed = true    // iCloud-only photos too (a small copy downloads quickly)
            o.deliveryMode = .highQualityFormat
            o.resizeMode = .fast
            o.isSynchronous = false
            PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: 768, height: 768), contentMode: .aspectFit, options: o) { img, _ in
                c.resume(returning: img)
            }
        }
    }

    private static func videoURL(_ a: PHAsset) async -> URL? {
        await withCheckedContinuation { c in
            let o = PHVideoRequestOptions()
            o.isNetworkAccessAllowed = true
            o.deliveryMode = .highQualityFormat
            PHImageManager.default().requestAVAsset(forVideo: a, options: o) { asset, _, _ in c.resume(returning: (asset as? AVURLAsset)?.url) }
        }
    }
}

struct AlbumPickerSheet: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var albums: [(id: String, name: String)] = []
    @State private var importExisting = true
    @State private var note: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Import what's already in it", isOn: $importExisting).tint(Color.accent)
                } footer: {
                    Text("New photos and videos you add to the album are imported each time you open Lifta, with suggested muscle tags to check. Videos become their best pose frames; the videos stay in Photos.")
                }
                Section {
                    Button { Task { await pick(AlbumSync.libraryID, "Whole library") } } label: {
                        HStack {
                            Label("Whole photo library", systemImage: "photo.stack").foregroundStyle(.primary)
                            Spacer()
                            if AlbumSync.name == "Whole library" { Image(systemName: "checkmark").foregroundStyle(Color.accent) }
                        }
                    }
                } footer: {
                    Text("Lifta looks through every photo, oldest first, for gym shots of you: one person filling the frame, skin showing, in a clear physique pose, and either flexing or in a gym. Clothed photos and other people are skipped. Found photos wait in Review. It keeps going while Lifta is open and picks up where it left off.")
                }
                if busy { HStack { ProgressView(); Text("Importing…").foregroundStyle(.secondary) } }
                if let note { Text(note).foregroundStyle(.secondary) }
                Section("Your albums") {
                    Button {
                        Task {
                            if let id = await AlbumSync.createAlbum() { await pick(id, "Lifta Progress") }
                            else { note = "Couldn't create the album. Allow full photo access in Settings › Lifta." }
                        }
                    } label: { Label("Create \u{201C}Lifta Progress\u{201D}", systemImage: "plus") }
                    ForEach(albums, id: \.id) { a in
                        Button { Task { await pick(a.id, a.name) } } label: {
                            HStack {
                                Text(a.name).foregroundStyle(.primary)
                                Spacer()
                                if AlbumSync.name == a.name { Image(systemName: "checkmark").foregroundStyle(Color.accent) }
                            }
                        }
                    }
                }
                if AlbumSync.name != nil {
                    Section { Button("Unlink album", role: .destructive) { AlbumSync.unlink(); dismiss() } }
                }
            }
            .navigationTitle("Link an album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task {
                if await AlbumSync.authorized() { albums = AlbumSync.albums() }
                else { note = "Lifta needs photo access to watch an album. Turn it on in Settings › Lifta › Photos." }
            }
        }
    }

    private func pick(_ id: String, _ name: String) async {
        busy = true
        await AlbumSync.stopAndWait()   // a running library scan would otherwise block this album
        AlbumSync.link(id: id, name: name, importExisting: importExisting, from: nil)
        let n = await AlbumSync.sync(ctx)
        busy = false
        note = "Linked \u{201C}\(name)\u{201D}. \(n) photo\(n == 1 ? "" : "s") imported."
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        dismiss()
    }
}

/// Is this a gym photo of you? Built for precision: it would rather skip a gym photo than import a beach selfie.
/// Needs one person filling the frame, clearly in a physique pose, and either a hard flex or a gym-looking scene.
enum GymPhoto {
    static let gymWords = ["gym", "fitness", "exercise", "weight", "dumbbell", "barbell", "locker", "sport", "athlet", "bodybuild"]

    /// `img` must be upright (PhotoCheck.upright). Returns the read (tags trimmed to what's bare) and the face print.
    static func check(_ img: CGImage) -> (read: PoseRead, face: Data?)? {
        let (read, skin) = PhotoCheck.read(img)
        guard let r = read, r.isPose, r.quality >= 0.5, r.framing >= 0.55, PhotoCheck.showsPhysique(skin) else { return nil }
        let orientation = CGImagePropertyOrientation.up
        let people = VNDetectHumanRectanglesRequest()
        people.upperBodyOnly = false
        let scene = VNClassifyImageRequest()
        do { try VNImageRequestHandler(cgImage: img, orientation: orientation).perform([people, scene]) } catch {
            print("GymPhoto: vision failed: \(error)")
            return nil
        }
        // Exactly one big person: group photos and crowds aren't progress photos.
        let big = (people.results ?? []).filter { $0.boundingBox.height >= 0.45 }
        guard big.count == 1 else { return nil }
        let gymScene = (scene.results ?? []).contains { o in o.confidence >= 0.3 && gymWords.contains { o.identifier.lowercased().contains($0) } }
        return r.flex >= 0.8 || gymScene ? (r, PhotoCheck.facePrint(img)) : nil
    }

    static func orientation(_ ui: UIImage) -> CGImagePropertyOrientation {
        switch ui.imageOrientation {
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        default: return .up
        }
    }

    static func fit(_ s: CGSize, _ side: CGFloat) -> CGSize {
        let k = min(1, side / max(s.width, s.height, 1))
        return CGSize(width: s.width * k, height: s.height * k)
    }
}
