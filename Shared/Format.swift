import Foundation

func fmtTime(_ s: Int) -> String {
    let a = abs(s)
    return (s < 0 ? "-" : "") + "\(a / 60):" + String(format: "%02d", a % 60)
}

func fmtWeight(_ w: Double) -> String {
    w.rounded() == w ? String(Int(w)) : String(format: "%.1f", w)
}
