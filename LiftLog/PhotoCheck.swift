import Photos
import SwiftData
import UIKit
import Vision

/// Checks a photo the way a person would before calling it a gym photo of you:
/// is skin showing where the tags say (no "legs" in jeans, no work shirts), is it your face, and when was it really taken.
/// All on the phone. Re-run on every photo whenever `version` goes up, and on new photos after each import.
enum PhotoCheck {
    static let version = 3   // 3: stores body-shape features so your pose fixes can teach the rest

    // MARK: Skin

    /// Skin test in YCbCr, which works across skin tones far better than RGB rules.
    static func isSkin(_ r: Double, _ g: Double, _ b: Double) -> Bool {
        let y = 0.299 * r + 0.587 * g + 0.114 * b
        let cb = 128 - 0.168736 * r - 0.331264 * g + 0.5 * b
        let cr = 128 + 0.5 * r - 0.418688 * g - 0.081312 * b
        return y > 35 && (133...180).contains(cr) && (77...135).contains(cb)
    }

    struct Skin: Equatable { var torso = 0.0, arms = 0.0, thighs = 0.0, shins = 0.0 }

    /// Bare skin is what a physique shot shows: a bare torso, or at least bare arms (tank top, sports bra).
    static func showsPhysique(_ s: Skin) -> Bool { s.torso >= 0.3 || s.arms >= 0.5 }

    /// Drops muscle tags for body parts that are covered (jeans or joggers aren't "Quads").
    static func tags(_ tags: [String], skin: Skin) -> [String] {
        tags.filter { t in
            switch t {
            case "Quads", "Hamstrings", "Glutes", "Legs": return skin.thighs >= 0.3
            case "Calves": return skin.shins >= 0.3
            case "Abs", "Obliques", "Chest": return skin.torso >= 0.3
            default: return true
            }
        }
    }

    /// Upright, small RGBA pixels so pose points (Vision, y up) and pixels line up.
    struct Pixels {
        let w: Int, h: Int
        let data: [UInt8]
        init?(_ cg: CGImage, maxSide: Int = 480) {
            let k = min(1, Double(maxSide) / Double(max(cg.width, cg.height)))
            let W = max(1, Int(Double(cg.width) * k)), H = max(1, Int(Double(cg.height) * k))
            w = W; h = H
            var buf = [UInt8](repeating: 0, count: W * H * 4)
            let ok = buf.withUnsafeMutableBytes { p -> Bool in
                guard let ctx = CGContext(data: p.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
                return true
            }
            guard ok else { return nil }
            data = buf
        }
        /// Vision point (0–1, y up) → is the pixel there skin. CGContext rows start at the top here.
        func skin(_ x: Double, _ y: Double) -> Bool? {
            let px = Int(x * Double(w)), py = Int((1 - y) * Double(h))
            guard px >= 0, py >= 0, px < w, py < h else { return nil }
            let i = (py * w + px) * 4
            return PhotoCheck.isSkin(Double(data[i]), Double(data[i + 1]), Double(data[i + 2]))
        }
    }

    /// Share of skin along limbs and inside the torso, from the pose read.
    static func skin(_ px: Pixels, _ read: PoseRead) -> Skin {
        let p = read.points
        func j(_ k: String) -> (Double, Double)? { p[k].map { ($0[0], $0[1]) } }
        func along(_ pairs: [(String, String)]) -> Double {
            var yes = 0, all = 0
            for (a, b) in pairs {
                guard let a = j(a), let b = j(b) else { continue }
                for t in stride(from: 0.15, through: 0.85, by: 0.1) {
                    if let s = px.skin(a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t) { all += 1; if s { yes += 1 } }
                }
            }
            return all == 0 ? 0 : Double(yes) / Double(all)
        }
        var out = Skin()
        out.arms = along([("left_shoulder_1_joint", "left_forearm_joint"), ("right_shoulder_1_joint", "right_forearm_joint"),
                          ("left_forearm_joint", "left_hand_joint"), ("right_forearm_joint", "right_hand_joint")])
        out.thighs = along([("left_upLeg_joint", "left_leg_joint"), ("right_upLeg_joint", "right_leg_joint")])
        out.shins = along([("left_leg_joint", "left_foot_joint"), ("right_leg_joint", "right_foot_joint")])
        if let ls = j("left_shoulder_1_joint"), let rs = j("right_shoulder_1_joint"), let lh = j("left_upLeg_joint") ?? j("right_upLeg_joint") {
            let x0 = min(ls.0, rs.0), x1 = max(ls.0, rs.0), top = (ls.1 + rs.1) / 2, bottom = lh.1
            let inset = (x1 - x0) * 0.2
            var yes = 0, all = 0
            for u in stride(from: 0.0, through: 1.0, by: 0.125) {
                for v in stride(from: 0.1, through: 0.9, by: 0.1) {
                    if let s = px.skin(x0 + inset + (x1 - x0 - 2 * inset) * u, top + (bottom - top) * v) { all += 1; if s { yes += 1 } }
                }
            }
            out.torso = all == 0 ? 0 : Double(yes) / Double(all)
        }
        return out
    }

    /// Draws a photo upright so pixels match pose points.
    static func upright(_ ui: UIImage, maxSide: CGFloat = 1024) -> CGImage? {
        let size = GymPhoto.fit(ui.size, maxSide)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in ui.draw(in: CGRect(origin: .zero, size: size)) }.cgImage
    }

    /// Pose, tags with covered body parts removed, and the skin numbers, for an upright image.
    static func read(_ cg: CGImage) -> (read: PoseRead?, skin: Skin) {
        guard let r = PoseEngine.read(cg), let px = Pixels(cg) else { return (nil, Skin()) }
        let s = skin(px, r)
        var r2 = r
        r2.tags = tags(r.tags, skin: s)
        return (r2, s)
    }

    // MARK: Faces

    /// A fingerprint of the biggest face, or nil when there's no clear face (back poses, faces cropped out).
    static func facePrint(_ cg: CGImage) -> Data? {
        let faces = VNDetectFaceRectanglesRequest()
        do { try VNImageRequestHandler(cgImage: cg).perform([faces]) } catch { print("PhotoCheck: face detect failed: \(error)"); return nil }
        guard let f = faces.results?.max(by: { $0.boundingBox.height < $1.boundingBox.height }), f.boundingBox.height >= 0.05 else { return nil }
        let W = Double(cg.width), H = Double(cg.height), b = f.boundingBox
        let rect = CGRect(x: (b.minX - b.width * 0.15) * W, y: (1 - b.maxY - b.height * 0.15) * H,
                          width: b.width * 1.3 * W, height: b.height * 1.3 * H).intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
        guard let crop = cg.cropping(to: rect) else { return nil }
        let fp = VNGenerateImageFeaturePrintRequest()
        do { try VNImageRequestHandler(cgImage: crop).perform([fp]) } catch { print("PhotoCheck: face print failed: \(error)"); return nil }
        guard let o = fp.results?.first else { return nil }
        return try? NSKeyedArchiver.archivedData(withRootObject: o, requiringSecureCoding: true)
    }

    static func decode(_ d: Data) -> VNFeaturePrintObservation? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: d)
    }

    static func distance(_ x: VNFeaturePrintObservation, _ y: VNFeaturePrintObservation) -> Double? {
        var d: Float = 0
        do { try x.computeDistance(&d, to: y) } catch { return nil }
        return Double(d)
    }

    /// Someone else when their face is much further from every one of your reference faces than your faces are from each other.
    /// Needs 3+ reference faces; until then nobody is flagged.
    static func isSomeoneElse(nearest: Double, refSpread: Double, refCount: Int) -> Bool {
        guard refCount >= 3 else { return false }
        return nearest > max(refSpread * 1.8, refSpread + 0.2)
    }

    /// Typical distance between your own reference faces (median of pairs).
    static func spread(_ refs: [VNFeaturePrintObservation]) -> Double {
        var ds: [Double] = []
        for i in refs.indices { for k in refs.indices where k > i { if let d = distance(refs[i], refs[k]) { ds.append(d) } } }
        return ds.sorted()[safe: ds.count / 2] ?? 0
    }

    // MARK: Dates

    /// When the original was taken, from the Photos library (needs photo access).
    @MainActor static func assetDate(_ assetID: String?) -> Date? {
        guard let id = assetID?.split(separator: "#").first.map(String.init), !id.isEmpty,
              PHPhotoLibrary.authorizationStatus(for: .readWrite) != .notDetermined else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject?.creationDate
    }

    // MARK: The pass

    private static var running = false
    static var isRunning: Bool { running }

    /// Checks photos not yet seen by this version: real date, pose and tags, gym-or-not for library finds, and who it is.
    @MainActor static func run(_ ctx: ModelContext) async {
        guard !running else { return }
        running = true
        defer { running = false }
        let all = (try? ctx.fetch(FetchDescriptor<BodyLog>(predicate: #Predicate { $0.hasPhoto }))) ?? []
        let todo = all.filter { $0.checked < version }
        guard !todo.isEmpty else { return }
        for (i, l) in todo.enumerated() {
            guard !l.isDeleted else { continue }
            // The real date, once (a date you set yourself later is left alone).
            if l.checked == 0, let d = assetDate(l.assetID), abs(d.timeIntervalSince(l.date)) > 3600 { l.date = d }
            guard let data = l.photo else { l.checked = version; continue }
            let fromLibrary = l.assetID != nil && l.assetID?.contains("#") != true && l.needsReview
            let result = await Task.detached(priority: .utility) { () -> (String?, [String], Skin, Data?, Double, [Double])? in
                guard let ui = UIImage(data: data), let cg = upright(ui) else { return nil }
                let (r, s) = read(cg)
                let face = facePrint(cg)
                guard let r else { return nil }   // no body found: no skin numbers, so change nothing
                return (r.isPose ? r.label : nil, r.tags, s, face, PoseEngine.stillScore(cg, r), PoseKNN.features(r.points))
            }.value
            guard !l.isDeleted else { continue }   // deleted while it was being read
            if let res = result {
                let (pose, newTags, skin, face, score, shape) = res
                if let pose, !l.poseByHand { l.pose = pose }   // a pose you picked is never overwritten
                l.poseFeatures = shape
                if l.assetID?.contains("#") != true, score > 0 { l.score = score }
                // Only ever take tags away for covered parts; your own tags otherwise stay.
                l.tags = tags(l.allTags, skin: skin)
                if l.tags.isEmpty, let p = pose.flatMap(PhysiquePose.named) { l.tags = tags(p.tags, skin: skin) }
                if l.tags.isEmpty { l.tags = newTags.isEmpty ? [l.tag] : newTags }
                l.facePrint = face
                if fromLibrary, l.flag == nil, !showsPhysique(skin) { l.flag = "notGym" }
            }
            l.checked = version
            if i % 5 == 4 { try? ctx.save(); try? await Task.sleep(nanoseconds: 120_000_000) }   // stay out of the way of scrolling
        }
        flagStrangers(all)
        try? ctx.save()
        await relabel(ctx)
    }

    /// Re-labels the photos Lifta labelled itself using the ones you labelled by hand (nearest body shapes).
    @MainActor static func relabel(_ ctx: ModelContext) async {
        let all = ((try? ctx.fetch(FetchDescriptor<BodyLog>(predicate: #Predicate { $0.hasPhoto }))) ?? []).filter { !$0.isDeleted }
        let examples = all.filter { $0.poseByHand && !$0.poseFeatures.isEmpty }.compactMap { l in l.pose.map { (features: l.poseFeatures, pose: $0) } }
        guard !examples.isEmpty else { return }
        var changed = 0
        for l in all where !l.poseByHand && !l.poseFeatures.isEmpty {
            guard let p = PoseKNN.classify(l.poseFeatures, examples: examples), p != l.pose, let pose = PhysiquePose.named(p) else { continue }
            // Swap only the old pose's tags for the new pose's; tags you added and the bare-skin trims stay.
            let old = l.pose.flatMap(PhysiquePose.named)?.tags ?? []
            let kept = l.allTags.filter { !old.contains($0) }
            l.pose = p
            l.tags = kept + PoseKNN.tags(for: pose, keepingLegsFrom: l.allTags).filter { !kept.contains($0) }
            changed += 1
        }
        if changed > 0 { try? ctx.save(); print("PhotoCheck: relabelled \(changed) photos from your corrections") }
    }

    /// Your faces come from photos you kept (reviewed, not flagged). New finds whose face is clearly someone else's are set aside.
    @MainActor static func flagStrangers(_ all: [BodyLog]) {
        let live = all.filter { !$0.isDeleted }
        let faces = Faces(live)
        for l in live where l.needsReview && l.flag == nil {
            guard let f = l.facePrint.flatMap(decode) else { continue }
            if faces.isStranger(f) { l.flag = "notYou" }
        }
    }

    /// Your face (photos you kept, and ones taken in Lifta) and faces you marked "Not me".
    /// A new face closer to a "not me" face than to yours is someone else; so is one far from all of yours.
    struct Faces {
        let mine: [VNFeaturePrintObservation]
        let others: [VNFeaturePrintObservation]
        let spread: Double

        @MainActor init(_ logs: [BodyLog]) {
            let live = logs.filter { !$0.isDeleted }
            mine = live.filter { !$0.needsReview && $0.flag == nil }.compactMap(\.facePrint).suffix(30).compactMap(PhotoCheck.decode)
            others = live.filter { $0.flag == "notYou" }.compactMap(\.facePrint).suffix(30).compactMap(PhotoCheck.decode)
            spread = PhotoCheck.spread(mine)
        }

        func isStranger(_ f: VNFeaturePrintObservation) -> Bool {
            let dMine = mine.compactMap { PhotoCheck.distance(f, $0) }.min()
            let dOther = others.compactMap { PhotoCheck.distance(f, $0) }.min()
            return PhotoCheck.isStranger(toMine: dMine, toOthers: dOther, spread: spread, mineCount: mine.count)
        }
    }

    /// Nearest "not me" face beats nearest "me" face → stranger. Otherwise far from every one of yours → stranger.
    static func isStranger(toMine: Double?, toOthers: Double?, spread: Double, mineCount: Int) -> Bool {
        if let m = toMine, let o = toOthers, o < m * 0.9 { return true }
        guard let m = toMine else { return false }
        return isSomeoneElse(nearest: m, refSpread: spread, refCount: mineCount)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
