import AVFoundation
import SwiftUI
import UIKit

// Reads the TV's colour through the iPhone's back camera. The TV won't share its picture over the
// network (Netflix, Prime and the rest block screen capture), so the camera is the colour sensor:
// prop the iPhone up facing the screen and the lights follow what's on it.
//
// Each frame is sampled on a small grid; brighter, more colourful pixels count more, the colour is
// made a little richer (lamps look washed out otherwise) and smoothed so the lights don't flicker.
final class ColorSampler: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published private(set) var color = Color.black
    @Published private(set) var running = false
    @Published private(set) var denied = false

    // Called on the main thread with red, green, blue (0-1) and brightness (0-1), about 15 times a second.
    @MainActor var onColor: ((Double, Double, Double, Double) -> Void)?
    // 0 = the colour as the camera sees it, 1 = much more saturated.
    var intensity: Double = 0.6

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "lights.camera")
    private var configured = false
    private var smooth: (r: Double, g: Double, b: Double, v: Double) = (0, 0, 0, 0)
    private var lastSent = Date.distantPast

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            begin()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { ok ? self.begin() : (self.denied = true) }
            }
        default:
            denied = true
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.running = false }
        }
    }

    private func begin() {
        queue.async {
            if !self.configured { self.configure() }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.running = self.session.isRunning }
        }
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .low
        if let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           let input = try? AVCaptureDeviceInput(device: camera),
           session.canAddInput(input) {
            session.addInput(input)
            if (try? camera.lockForConfiguration()) != nil {
                if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
                camera.unlockForConfiguration()
            }
        }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        configured = true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        let row = CVPixelBufferGetBytesPerRow(pixels)
        let bytes = base.assumingMemoryBound(to: UInt8.self)

        // A 24 x 16 grid over the middle 80% of the frame (the edges are usually the room, not the TV).
        var r = 0.0, g = 0.0, b = 0.0, weight = 0.0, light = 0.0, count = 0.0
        let columns = 24, rows = 16
        for y in 0..<rows {
            let py = Int(Double(height) * (0.1 + 0.8 * (Double(y) + 0.5) / Double(rows)))
            for x in 0..<columns {
                let px = Int(Double(width) * (0.1 + 0.8 * (Double(x) + 0.5) / Double(columns)))
                let p = bytes + py * row + px * 4
                let blue = Double(p[0]) / 255, green = Double(p[1]) / 255, red = Double(p[2]) / 255
                let high = max(red, green, blue), low = min(red, green, blue)
                let saturation = high > 0 ? (high - low) / high : 0
                let w = 0.15 + high * (0.4 + saturation * 2)
                r += red * w; g += green * w; b += blue * w; weight += w
                light += high; count += 1
            }
        }
        guard weight > 0 else { return }
        var colour = (r: r / weight, g: g / weight, b: b / weight)
        colour = Self.richer(colour, by: intensity)
        let value = light / count

        // Smooth: quick to follow, slow enough not to flicker.
        let k = 0.35
        smooth.r += (colour.r - smooth.r) * k
        smooth.g += (colour.g - smooth.g) * k
        smooth.b += (colour.b - smooth.b) * k
        smooth.v += (value - smooth.v) * k

        guard Date().timeIntervalSince(lastSent) >= 1.0 / 15 else { return }
        lastSent = Date()
        let s = smooth
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.color = Color(red: s.r, green: s.g, blue: s.b)
                // Lamps need some light to show a colour: 15% at the darkest.
                self.onColor?(s.r, s.g, s.b, max(0.15, min(1, s.v * 1.4)))
            }
        }
    }

    // Pushes the colour away from grey and makes its brightest channel full, so the lamp shows a hue.
    private static func richer(_ c: (r: Double, g: Double, b: Double), by amount: Double) -> (r: Double, g: Double, b: Double) {
        let grey = (c.r + c.g + c.b) / 3
        let boost = 1 + amount * 1.5
        var r = grey + (c.r - grey) * boost, g = grey + (c.g - grey) * boost, b = grey + (c.b - grey) * boost
        r = max(0, r); g = max(0, g); b = max(0, b)
        let top = max(r, g, b)
        guard top > 0.001 else { return (1, 0.85, 0.7) } // black screen: a warm dim glow
        return (r / top, g / top, b / top)
    }
}

// What the camera sees, behind the sync controls.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
