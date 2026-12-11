import AVFoundation
import PhotosUI
import SwiftData
import SwiftUI

/// AVFoundation camera: front/back, flash, zoom (0.5× when an ultra wide exists), photo capture.
final class CameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    @Published var front = true
    @Published var flash: AVCaptureDevice.FlashMode = .auto
    @Published var zoomLevels: [Double] = [1, 2]
    @Published var zoom: Double = 1
    @Published var denied = false
    var onPhoto: ((Data) -> Void)?

    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "liftlog.camera")
    private var input: AVCaptureDeviceInput?
    private var baseZoom: CGFloat = 1

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { if ok { self.configure() } else { self.denied = true } }
            }
        default: denied = true
        }
    }

    func stop() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }
    func flip() { front.toggle(); configure() }

    private func device(front: Bool) -> AVCaptureDevice? {
        if front { return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) }
        return AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    private func configure() {
        let front = self.front
        queue.async {
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            if let old = self.input { self.session.removeInput(old) }
            guard let d = self.device(front: front), let i = try? AVCaptureDeviceInput(device: d), self.session.canAddInput(i) else {
                self.session.commitConfiguration()
                print("Camera: no usable camera")
                return
            }
            self.session.addInput(i)
            self.input = i
            if !self.session.outputs.contains(self.output), self.session.canAddOutput(self.output) { self.session.addOutput(self.output) }
            if let c = self.output.connection(with: .video) {
                if c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
                if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = front }
            }
            self.session.commitConfiguration()
            // On multi-camera devices zoom factor 1 is the ultra wide; the first switch-over is "1×".
            self.baseZoom = CGFloat(d.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 1)
            let levels: [Double] = self.baseZoom > 1 ? [0.5, 1, 2] : [1, 2]
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async {
                self.zoomLevels = levels
                self.setZoom(1)
            }
        }
    }

    func setZoom(_ z: Double) {
        zoom = z
        queue.async {
            guard let d = self.input?.device else { return }
            let factor = min(max(CGFloat(z) * self.baseZoom, d.minAvailableVideoZoomFactor), d.maxAvailableVideoZoomFactor)
            do {
                try d.lockForConfiguration()
                d.videoZoomFactor = factor
                d.unlockForConfiguration()
            } catch {
                print("Camera: zoom failed: \(error)")
            }
        }
    }

    func capture() {
        let flash = self.flash
        queue.async {
            let settings = AVCapturePhotoSettings()
            if self.output.supportedFlashModes.contains(flash) { settings.flashMode = flash }
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error { print("Camera: capture failed: \(error)"); return }
        guard let data = photo.fileDataRepresentation() else { return }
        let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.7) ?? data
        DispatchQueue.main.async { self.onPhoto?(jpeg) }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.preview.session = session
        v.preview.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ v: PreviewView, context: Context) {}
}

private struct Thirds: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 1...2 {
            let x = r.minX + r.width * CGFloat(i) / 3, y = r.minY + r.height * CGFloat(i) / 3
            p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
            p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
        }
        return p
    }
}

/// Progress photo camera: tag, ghost of your last photo of that tag, grid, timer, flash, zoom, flip, library import.
struct CameraView: View {
    @State var tag: String
    var onSave: (Data, String) -> Void
    /// Stay open after each shot so you can take several.
    var multiple = false
    @State private var shots = 0
    @Environment(\.dismiss) private var dismiss
    @StateObject private var cam = CameraModel()
    @Query(sort: \BodyLog.date, order: .reverse) private var logs: [BodyLog]
    @State private var grid = true
    @State private var ghost = true
    @State private var timer = 0
    @State private var count: Int?
    @State private var flashOverlay = false
    @State private var item: PhotosPickerItem?

    private var lastPhoto: UIImage? {
        logs.first { $0.allTags.contains(tag) && $0.photo != nil }?.photo.flatMap { UIImage(data: $0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                CameraPreview(session: cam.session)
                if ghost, let img = lastPhoto {
                    Image(uiImage: img).resizable().scaledToFill().opacity(0.3).allowsHitTesting(false)
                }
                if grid { Thirds().stroke(.white.opacity(0.25), lineWidth: 1).allowsHitTesting(false) }
                if let count {
                    Text("\(count)").font(.system(size: 120, weight: .heavy)).foregroundStyle(.white).shadow(radius: 20)
                }
                if flashOverlay { Color.white.opacity(0.85).allowsHitTesting(false) }
                if cam.denied {
                    VStack(spacing: 10) {
                        Text("Camera access is off").font(.headline)
                        Text("Turn it on in Settings › Spotter › Camera, or upload from your library.").font(.subheadline)
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }
                    .padding()
                }
                VStack {
                    HStack(spacing: 8) {
                        pill(systemImage: shots > 0 ? "checkmark" : "xmark", text: shots > 0 ? "Done · \(shots)" : nil, on: shots > 0,
                             label: shots > 0 ? "Done, \(shots) photos" : "Close") { dismiss() }
                        Spacer()
                        pill(systemImage: cam.flash == .off ? "bolt.slash.fill" : "bolt.fill",
                             text: cam.flash == .auto ? "Auto" : cam.flash == .on ? "On" : "Off", on: cam.flash != .off, label: "Flash") {
                            cam.flash = cam.flash == .auto ? .on : cam.flash == .on ? .off : .auto
                        }
                        pill(systemImage: "timer", text: timer == 0 ? "Off" : "\(timer)s", on: timer > 0, label: "Self-timer") {
                            timer = timer == 0 ? 3 : timer == 3 ? 10 : 0
                        }
                        pill(systemImage: "grid", on: grid, label: "Grid") { grid.toggle() }
                        pill(systemImage: "person.crop.rectangle", on: ghost && lastPhoto != nil, label: "Ghost of last photo") { ghost.toggle() }
                            .disabled(lastPhoto == nil)
                    }
                    if ghost, lastPhoto != nil {
                        Text("Ghost: your last \(tag.lowercased()) photo. Line yourself up.").font(.caption).foregroundStyle(.white)
                            .shadow(radius: 3)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        ForEach(cam.zoomLevels, id: \.self) { z in
                            Button { cam.setZoom(z) } label: {
                                Text(z == 0.5 ? ".5×" : "\(Int(z))×").font(.caption.bold())
                                    .frame(width: 36, height: 36)
                                    .foregroundStyle(cam.zoom == z ? Color.yellow : Color.white)
                                    .background(.black.opacity(cam.zoom == z ? 0.6 : 0.35), in: Circle())
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }
                .padding(12)
            }
            .clipped()

            VStack(spacing: 14) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(PhotoTag.all, id: \.self) { t in
                            Button(t.uppercased()) { tag = t }
                                .font(.caption.bold()).foregroundStyle(tag == t ? Color.yellow : Color.secondary)
                        }
                    }
                    .padding(.horizontal)
                }
                HStack {
                    PhotosPicker(selection: $item, matching: .images) {
                        Image(systemName: "photo.on.rectangle").font(.title2).frame(width: 52, height: 52)
                            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .accessibilityLabel("Choose from library")
                    Spacer()
                    Button(action: shoot) {
                        Circle().fill(.white).frame(width: 60, height: 60)
                            .overlay(Circle().stroke(.white, lineWidth: 4).padding(-7))
                    }
                    .disabled(count != nil || cam.denied)
                    .accessibilityLabel("Take photo")
                    Spacer()
                    Button { cam.flip() } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera").font(.title2).frame(width: 52, height: 52)
                            .background(.white.opacity(0.12), in: Circle())
                    }
                    .accessibilityLabel("Switch camera")
                }
                .padding(.horizontal, 24)
                Text("\(cam.front ? "Front" : "Back") camera · \(timer > 0 ? "\(timer)s timer, prop your phone up" : "tap to take a \(tag.lowercased()) photo")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 14)
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .onAppear { cam.start() }
        .onDisappear { cam.stop() }
        .onChange(of: item) { _, new in
            Task {
                guard let d = try? await new?.loadTransferable(type: Data.self) else { return }
                onSave(UIImage(data: d)?.jpegData(compressionQuality: 0.7) ?? d, tag)
                if multiple { shots += 1 } else { dismiss() }
            }
        }
    }

    private func shoot() {
        let t = tag
        cam.onPhoto = { data in
            onSave(data, t)
            if multiple { shots += 1 } else { dismiss() }
        }
        Task { @MainActor in
            if timer > 0 {
                for i in stride(from: timer, to: 0, by: -1) {
                    count = i
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                count = nil
            }
            withAnimation(.easeOut(duration: 0.3)) { flashOverlay = true }
            cam.capture()
            try? await Task.sleep(nanoseconds: 200_000_000)
            withAnimation(.easeOut(duration: 0.3)) { flashOverlay = false }
        }
    }

    private func pill(systemImage: String, text: String? = nil, on: Bool = false, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                if let text { Text(text) }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(on ? Color.yellow : Color.white)
            .padding(.horizontal, 10).frame(minWidth: 36, minHeight: 36)
            .background(.black.opacity(0.45), in: Capsule())
        }
        .accessibilityLabel(label)
    }
}
