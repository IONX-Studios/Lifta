// Runs the app's pose engine on a video and writes what it would pick.
// Build: swiftc -O LiftLog/Logic.swift LiftLog/PoseEngine.swift tools/posetest/main.swift -o posetest
// Usage: ./posetest video.mp4 outdir [Chest,Shoulders,...]
import AVFoundation
import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: posetest video outdir [muscles]"); exit(2) }
let url = URL(fileURLWithPath: args[1]), out = URL(fileURLWithPath: args[2])
let focus = args.count > 3 ? args[3].split(separator: ",").map(String.init) : []
try? FileManager.default.createDirectory(at: out.appendingPathComponent("picks"), withIntermediateDirectories: true)

let a = await PoseEngine.analyze(url)
let sc = PoseEngine.scores(a.frames)
var rows: [[String: Any]] = []
for (i, f) in a.frames.enumerated() {
    let r = f.read
    rows.append(["t": (f.time * 100).rounded() / 100, "label": r?.label ?? "none", "rejected": r?.rejected ?? "",
                 "tags": r?.tags ?? [], "flex": r?.flex ?? 0, "conf": ((r?.quality ?? 0) * 100).rounded() / 100,
                 "framing": ((r?.framing ?? 0) * 100).rounded() / 100, "sharp": (f.sharp * 100).rounded() / 100,
                 "light": (f.light * 100).rounded() / 100, "score": (sc[i] * 100).rounded() / 100,
                 "pts": (r?.points ?? [:]).mapValues { $0.map { ($0 * 100).rounded() / 100 } }])
    if let d = f.thumb { try? d.write(to: out.appendingPathComponent(String(format: "frame-%03d.jpg", i))) }
}
let picks = PoseEngine.suggest(a.frames, focus: focus, windows: [])
var pickRows: [[String: Any]] = []
for (n, p) in picks.enumerated() {
    let name = PhysiquePose.named(p.pose ?? "")?.name ?? (p.pose ?? "?")
    pickRows.append(["t": p.time, "pose": name, "tags": p.tags, "score": (p.score * 100).rounded(), "kept": p.relevant])
    if let img = await PoseEngine.image(url, at: p.time, size: 1280), let d = PoseEngine.jpeg(img, quality: 0.85) {
        let file = String(format: "%02d-%@-%d.jpg", n + 1, (p.pose ?? "pose"), Int((p.score * 100).rounded()))
        try? d.write(to: out.appendingPathComponent("picks").appendingPathComponent(file))
    }
    print(String(format: "%5.2fs  %-20@ score %3d  %@", p.time, name as NSString, Int((p.score * 100).rounded()), p.tags.joined(separator: ", ")))
}
let json = try JSONSerialization.data(withJSONObject: ["duration": a.duration, "frames": rows, "picks": pickRows], options: [.prettyPrinted, .sortedKeys])
try json.write(to: out.appendingPathComponent("report.json"))
print("frames: \(a.frames.count), picks: \(picks.count)")
