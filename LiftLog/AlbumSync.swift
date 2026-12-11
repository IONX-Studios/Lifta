import AVFoundation
import Photos
import SwiftData
import SwiftUI

/// A linked Photos album: new photos and videos in it are imported when LiftLog opens, with suggested tags to review.
@MainActor enum AlbumSync {
    static let idKey = "albumID", nameKey = "albumName", syncedKey = "albumSyncedThrough"
    static var name: String? { UserDefaults.standard.string(forKey: nameKey) }
    private static var running = false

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

    static func link(id: String, name: String, importExisting: Bool) {
        let d = UserDefaults.standard
        d.set(id, forKey: idKey)
        d.set(name, forKey: nameKey)
        d.set(importExisting ? 0 : Date.now.timeIntervalSince1970, forKey: syncedKey)
    }

    static func unlink() {
        for k in [idKey, nameKey, syncedKey] { UserDefaults.standard.removeObject(forKey: k) }
    }

    /// Creates an album named "Spotter Progress" and returns its id.
    static func createAlbum() async -> String? {
        final class Box: @unchecked Sendable { var id: String? }
        let box = Box()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                box.id = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: "Spotter Progress").placeholderForCreatedAssetCollection.localIdentifier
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
        guard status == .authorized || status == .limited,
              let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject else { return 0 }
        running = true
        defer { running = false }
        let since = Date(timeIntervalSince1970: d.double(forKey: syncedKey))
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "creationDate > %@", since as NSDate)
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(in: album, options: opts).enumerateObjects { a, _, _ in assets.append(a) }
        let have = Set(Store.all(BodyLog.self, ctx).compactMap(\.assetID).map { String($0.split(separator: "#").first ?? "") })
        let workouts = Store.all(Workout.self, ctx).filter { $0.end != nil }
        var added = 0
        for a in assets {
            defer { if let c = a.creationDate { d.set(c.timeIntervalSince1970, forKey: syncedKey) } }
            guard !have.contains(a.localIdentifier) else { continue }
            let date = a.creationDate ?? .now
            let trained = workouts.first { Calendar.current.isDate($0.start, inSameDayAs: date) }?.sortedEntries.map { PhotoTag.forMuscle($0.muscle) } ?? []
            if a.mediaType == .image, let data = await imageData(a), let ui = UIImage(data: data) {
                let small = ui.size.width > 2048 || ui.size.height > 2048
                    ? ui.preparingThumbnail(of: CGSize(width: ui.size.width * 2048 / max(ui.size.width, ui.size.height),
                                                       height: ui.size.height * 2048 / max(ui.size.width, ui.size.height))) ?? ui : ui
                guard let jpeg = small.jpegData(compressionQuality: 0.7) else { continue }
                let r = VideoFrames.read(ui: ui)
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
                    Text("New photos and videos you add to the album are imported each time you open Spotter, with suggested muscle tags to check. Videos become their best pose frames; the videos stay in Photos.")
                }
                if busy { HStack { ProgressView(); Text("Importing…").foregroundStyle(.secondary) } }
                if let note { Text(note).foregroundStyle(.secondary) }
                Section("Your albums") {
                    Button {
                        Task {
                            if let id = await AlbumSync.createAlbum() { await pick(id, "Spotter Progress") }
                            else { note = "Couldn't create the album. Allow full photo access in Settings › Spotter." }
                        }
                    } label: { Label("Create \u{201C}Spotter Progress\u{201D}", systemImage: "plus") }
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
                else { note = "Spotter needs photo access to watch an album. Turn it on in Settings › Spotter › Photos." }
            }
        }
    }

    private func pick(_ id: String, _ name: String) async {
        AlbumSync.link(id: id, name: name, importExisting: importExisting)
        busy = true
        let n = await AlbumSync.sync(ctx)
        busy = false
        note = "Linked \u{201C}\(name)\u{201D}. \(n) photo\(n == 1 ? "" : "s") imported."
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        dismiss()
    }
}
