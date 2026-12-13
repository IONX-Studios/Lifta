import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

// Pose detection and frame picking. No UIKit, so the same code runs in the app and in the Mac test tool (tools/posetest).

struct FrameInfo {
    let time: Double
    let read: PoseRead?
    /// Small JPEG for instant scrubbing.
    let thumb: Data?
    /// 0–1, relative to the sharpest frame of the same video.
    var sharp: Double
    /// Mean brightness of the body area, 0–1.
    let light: Double
}

struct FrameSuggestion {
    let time: Double
    let tags: [String]
    let score: Double
    let pose: String?
    /// Shows a muscle you trained (or was asked for in a guided video); kept by default.
    let relevant: Bool
}

enum PoseEngine {
    /// Reads poses about 5 times a second (fast pose changes still get caught), and measures sharpness and light.
    static func analyze(_ url: URL) async -> (duration: Double, frames: [FrameInfo], date: Date?) {
        let asset = AVURLAsset(url: url)
        guard let dur = try? await asset.load(.duration), dur.seconds > 0 else { return (0, [], nil) }
        let date = try? await asset.load(.creationDate)?.load(.dateValue)
        let gen = generator(asset, size: 640)
        let n = min(200, max(12, Int(dur.seconds * 5)))
        let times = (0..<n).map { CMTime(seconds: dur.seconds * (Double($0) + 0.5) / Double(n), preferredTimescale: 600) }
        var out: [FrameInfo] = []
        for await r in gen.images(for: times) {
            switch r {
            case .success(requestedTime: let t, image: let img, actualTime: _):
                let read = read(img)
                let m = measure(img, around: read)
                out.append(FrameInfo(time: t.seconds, read: read, thumb: jpeg(img, quality: 0.5, maxSide: 360), sharp: m.sharp, light: m.light))
            case .failure(requestedTime: let t, error: let e):
                print("PoseEngine: frame at \(t.seconds)s failed: \(e)")
            }
        }
        out.sort { $0.time < $1.time }
        // Sharpness only means something compared with the rest of this video.
        let top = out.map(\.sharp).max() ?? 0
        if top > 0 { for i in out.indices { out[i].sharp /= top } }
        return (dur.seconds, out, date ?? nil)
    }

    static func image(_ url: URL, at t: Double, size: CGFloat) async -> CGImage? {
        try? await generator(AVURLAsset(url: url), size: size).image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }

    private static func generator(_ asset: AVAsset, size: CGFloat) -> AVAssetImageGenerator {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: size, height: size)
        let tol = CMTime(seconds: 0.05, preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol
        return gen
    }

    static func jpeg(_ img: CGImage, quality: Double, maxSide: Int? = nil) -> Data? {
        var src = img
        if let maxSide, max(img.width, img.height) > maxSide {
            let k = Double(maxSide) / Double(max(img.width, img.height))
            let w = Int(Double(img.width) * k), h = Int(Double(img.height) * k)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let small = ctx.makeImage() else { return nil }
            src = small
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, src, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    static func read(_ img: CGImage, orientation: CGImagePropertyOrientation = .up) -> PoseRead? {
        read(VNImageRequestHandler(cgImage: img, orientation: orientation, options: [:]))
    }

    /// Live camera frames (posing coach).
    static func read(_ px: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> PoseRead? {
        read(VNImageRequestHandler(cvPixelBuffer: px, orientation: orientation, options: [:]))
    }

    private static func read(_ handler: VNImageRequestHandler) -> PoseRead? {
        let req = VNDetectHumanBodyPoseRequest()
        do { try handler.perform([req]) } catch {
            print("PoseEngine: pose failed: \(error)")
            return nil
        }
        // The biggest person in frame is you; ignore anyone in the background.
        guard let obs = req.results?.max(by: { size($0) < size($1) }), let pts = try? obs.recognizedPoints(.all) else { return nil }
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
            // Low threshold: an arm in front of the body is often detected with low confidence but in the right place.
            if let p = pts[j], p.confidence > 0.15 { joints[key] = (Double(p.location.x), Double(p.location.y), Double(p.confidence)) }
        }
        return PoseScore.read(joints)
    }

    private static func size(_ o: VNHumanBodyPoseObservation) -> Double {
        guard let pts = try? o.recognizedPoints(.all) else { return 0 }
        let ps = pts.values.filter { $0.confidence > 0.3 }.map(\.location)
        guard let x0 = ps.map(\.x).min(), let x1 = ps.map(\.x).max(), let y0 = ps.map(\.y).min(), let y1 = ps.map(\.y).max() else { return 0 }
        return Double((x1 - x0) * (y1 - y0))
    }

    /// Sharpness (variance of the Laplacian) and brightness of the body area, on a small grayscale copy.
    static func measure(_ img: CGImage, around r: PoseRead?) -> (sharp: Double, light: Double) {
        let w = 240, h = max(1, Int(Double(img.height) * 240 / Double(max(img.width, 1))))
        var px = [UInt8](repeating: 0, count: w * h)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return (0, 0.5) }
        // Body box from the joints (Vision's y points up; pixel rows go down).
        var x0 = 1, x1 = w - 2, y0 = 1, y1 = h - 2
        if let pts = r?.points.values, !pts.isEmpty {
            let xs = pts.map { $0[0] }, ys = pts.map { 1 - $0[1] }
            x0 = max(1, Int((xs.min()! - 0.05) * Double(w))); x1 = min(w - 2, Int((xs.max()! + 0.05) * Double(w)))
            y0 = max(1, Int((ys.min()! - 0.08) * Double(h))); y1 = min(h - 2, Int((ys.max()! + 0.05) * Double(h)))
        }
        guard x1 > x0 + 4, y1 > y0 + 4 else { return (0, 0.5) }
        var sum = 0.0, sumSq = 0.0, light = 0.0, n = 0.0
        for y in y0...y1 {
            for x in x0...x1 {
                let c = Double(px[y * w + x])
                let lap = 4 * c - Double(px[y * w + x - 1]) - Double(px[y * w + x + 1]) - Double(px[(y - 1) * w + x]) - Double(px[(y + 1) * w + x])
                sum += lap; sumSq += lap * lap; light += c; n += 1
            }
        }
        let mean = sum / n
        return (sumSq / n - mean * mean, light / n / 255)
    }

    /// Score for a single photo (no neighbouring frames to compare with).
    static func stillScore(_ img: CGImage, _ r: PoseRead?) -> Double {
        guard let r, r.isPose else { return 0.2 }
        let m = measure(img, around: r)
        return PoseScore.frameScore(r, sharp: m.sharp / (m.sharp + 150), light: 1 - min(abs(m.light - 0.5) / 0.4, 1), still: 1)
    }

    /// 0–1 score for every frame (0 for frames that aren't a clear pose).
    static func scores(_ frames: [FrameInfo]) -> [Double] {
        frames.indices.map { i in
            guard let r = frames[i].read, r.isPose else { return 0 }
            let near = [i - 1, i + 1].filter { frames.indices.contains($0) }.compactMap { frames[$0].read }
            let still = near.isEmpty ? 0.5 : 1 - near.map { PoseScore.motion(r, $0) }.reduce(0, +) / Double(near.count)
            let light = 1 - min(abs(frames[i].light - 0.5) / 0.4, 1)
            return PoseScore.frameScore(r, sharp: frames[i].sharp, light: light, still: still)
        }
    }

    /// One frame per pose you hit (the sharpest, best-framed, stillest moment of it).
    /// Guided videos: the best frame inside each pose's time window.
    static func suggest(_ frames: [FrameInfo], focus: [String], windows: [PoseWindow]) -> [FrameSuggestion] {
        let sc = scores(frames)
        if !windows.isEmpty {
            return windows.compactMap { w in
                let inside = frames.indices.filter { frames[$0].time >= w.from + 0.4 && frames[$0].time <= w.to }
                let match = inside.filter { frames[$0].read?.label == w.pose.id }
                // Prefer the pose you were asked for; otherwise the best clear frame in that window.
                let pool = match.isEmpty ? inside.filter { sc[$0] > 0 } : match
                guard let best = pool.max(by: { sc[$0] < sc[$1] }) ?? inside.last else { return nil }
                let seen = frames[best].read?.tags ?? []
                let tags = w.pose.tags + seen.filter { !w.pose.tags.contains($0) }
                return FrameSuggestion(time: frames[best].time, tags: tags, score: sc[best], pose: w.pose.id, relevant: true)
            }
        }
        var best: [String: Int] = [:]
        for i in frames.indices where sc[i] >= 0.45 {
            guard let label = frames[i].read?.label else { continue }
            // Only poses you actually held (a neighbouring frame shows the same pose), not a moment passing through.
            let held = [i - 1, i + 1].contains { frames.indices.contains($0) && frames[$0].read?.label == label }
            if !held { continue }
            if (frames[i].read?.flex ?? 0) < 0.6 && label.contains("-") { continue }
            if sc[i] > (best[label].map { sc[$0] } ?? 0) { best[label] = i }
        }
        // A "relaxed" moment right next to a flex from the same side is just you settling into that flex.
        for (label, i) in best where !label.contains("-") {
            let view = label
            let nearFlex = frames.indices.contains { k in
                abs(frames[k].time - frames[i].time) < 1.5 && (frames[k].read?.label.hasPrefix(view + "-") ?? false)
                    && frames[k].read?.isPose == true
            }
            if nearFlex { best[label] = nil }
        }
        // One held moment read as two poses (arms passing through a double biceps on the way to a victory, say):
        // keep only the better frame of any two within 1.2 s of each other.
        var kept: [String: Int] = [:]
        for (label, i) in best.sorted(by: { sc[$0.value] > sc[$1.value] })
        where !kept.values.contains(where: { abs(frames[$0].time - frames[i].time) < 1.2 }) { kept[label] = i }
        best = kept
        let want = Set(focus)
        return best.map { label, i in
            let tags = frames[i].read?.tags ?? []
            return FrameSuggestion(time: frames[i].time, tags: tags, score: sc[i], pose: label,
                                   relevant: want.isEmpty || !want.isDisjoint(with: tags) || !label.contains("-"))
        }
        .sorted { ($0.relevant ? 0 : 1, -$0.score) < ($1.relevant ? 0 : 1, -$1.score) }
        .prefix(10).map { $0 }
    }
}

struct PoseWindow: Equatable {
    let pose: PhysiquePose
    let from: Double
    let to: Double
}
