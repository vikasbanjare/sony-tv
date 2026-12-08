import AVFoundation
import SwiftUI
import UIKit

// One reading of the TV: a colour to show (0-1 each, already at full strength), how bright the picture
// is (0-1), and whether the picture is close to white/grey (then the lights go white, not a tint).
struct TVColor {
    var r: Double, g: Double, b: Double
    var brightness: Double
    var white: Bool
}

// Reads the TV's colour through the iPhone's back camera. The TV won't share its picture over the
// network (Netflix, Prime and the rest block screen capture), so the camera is the colour sensor:
// prop the iPhone up facing the screen and the lights follow what's on it.
//
// To see the colours the TV shows rather than what a camera thinks looks nice:
//   - white balance is locked to daylight (6500 K, what TVs are made to), so a blue scene stays blue
//     instead of being "corrected" to grey;
//   - exposure is held down, so the bright screen isn't burnt out to white;
//   - only the part of the picture inside the on-screen box (where the TV is) is read.
// The colour is then turned into a hue: grey scenes become white light, coloured scenes become that
// colour at full strength, and it's smoothed so the lights don't flicker.
final class ColorSampler: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published private(set) var color = Color.black
    @Published private(set) var running = false
    @Published private(set) var denied = false

    // Called on the main thread about 12 times a second.
    @MainActor var onColor: ((TVColor) -> Void)?
    // 0 = colours as the camera sees them, 1 = much richer.
    var intensity: Double = 0.6
    // The box the TV should be in, in the preview's coordinates (0-1), and the preview's size.
    var box = CGRect(x: 0.06, y: 0.3, width: 0.88, height: 0.28)
    var viewSize = CGSize(width: 390, height: 844)

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "lights.camera")
    private var configured = false
    private var camera: AVCaptureDevice?
    private var smooth = (r: 0.0, g: 0.0, b: 0.0, v: 0.0, s: 0.0)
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

    // 1 = normal, up to 5 to fill the box with a TV that's far away.
    func zoom(_ factor: Double) {
        queue.async {
            guard let camera = self.camera, (try? camera.lockForConfiguration()) != nil else { return }
            let top = min(5, camera.activeFormat.videoMaxZoomFactor)
            camera.videoZoomFactor = CGFloat(max(1, min(top, factor)))
            camera.unlockForConfiguration()
        }
    }

    private func begin() {
        queue.async {
            if !self.configured { self.configure() }
            if !self.session.isRunning { self.session.startRunning() }
            self.lockColours()
            DispatchQueue.main.async { self.running = self.session.isRunning }
        }
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
            camera = device
        }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        // Upright frames, the same way round as the preview, so the box lines up.
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        session.commitConfiguration()
        configured = true
    }

    // Daylight white balance, darker exposure. Done once the camera is running.
    private func lockColours() {
        guard let camera, (try? camera.lockForConfiguration()) != nil else { return }
        defer { camera.unlockForConfiguration() }
        if camera.isWhiteBalanceModeSupported(.locked) {
            var gains = camera.deviceWhiteBalanceGains(for: .init(temperature: 6500, tint: 0))
            let top = camera.maxWhiteBalanceGain
            gains.redGain = max(1, min(top, gains.redGain))
            gains.greenGain = max(1, min(top, gains.greenGain))
            gains.blueGain = max(1, min(top, gains.blueGain))
            camera.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
        }
        if camera.isExposureModeSupported(.continuousAutoExposure) { camera.exposureMode = .continuousAutoExposure }
        camera.setExposureTargetBias(max(camera.minExposureTargetBias, -1.5), completionHandler: nil)
        if camera.isLowLightBoostSupported { camera.automaticallyEnablesLowLightBoostWhenAvailable = false }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return }
        let width = Double(CVPixelBufferGetWidth(pixels)), height = Double(CVPixelBufferGetHeight(pixels))
        let row = CVPixelBufferGetBytesPerRow(pixels)
        let bytes = base.assumingMemoryBound(to: UInt8.self)

        // Where the on-screen box falls in the frame (the preview fills the screen and crops the rest).
        let view = viewSize
        let scale = max(view.width / width, view.height / height)
        let offsetX = (width * scale - view.width) / 2, offsetY = (height * scale - view.height) / 2
        func frameX(_ x: Double) -> Int { Int(max(0, min(width - 1, (x * view.width + offsetX) / scale))) }
        func frameY(_ y: Double) -> Int { Int(max(0, min(height - 1, (y * view.height + offsetY) / scale))) }

        // Average in linear light (as the screen emits it), brighter and more colourful pixels counting more.
        var r = 0.0, g = 0.0, b = 0.0, weight = 0.0, light = 0.0, count = 0.0
        let columns = 32, rows = 18
        for j in 0..<rows {
            let py = frameY(box.minY + box.height * (Double(j) + 0.5) / Double(rows))
            for i in 0..<columns {
                let px = frameX(box.minX + box.width * (Double(i) + 0.5) / Double(columns))
                let p = bytes + py * row + px * 4
                let blue = Self.linear(p[0]), green = Self.linear(p[1]), red = Self.linear(p[2])
                let high = max(red, green, blue), low = min(red, green, blue)
                let saturation = high > 0 ? (high - low) / high : 0
                let w = 0.05 + high * (0.5 + saturation * 3)
                r += red * w; g += green * w; b += blue * w; weight += w
                light += high; count += 1
            }
        }
        guard weight > 0 else { return }
        let (hue, saturation, _) = Self.hsv(r / weight, g / weight, b / weight)
        let value = light / count

        // Smooth: quick to follow, slow enough not to flicker. Hue is smoothed as an RGB mix below.
        let k = 0.3
        if saturation > 0.04 { // a grey picture has no real hue; keep the last one
            let target = Self.rgb(hue, 1, 1)
            smooth.r += (target.0 - smooth.r) * k
            smooth.g += (target.1 - smooth.g) * k
            smooth.b += (target.2 - smooth.b) * k
        }
        smooth.s += (saturation - smooth.s) * k
        smooth.v += (value - smooth.v) * k

        guard Date().timeIntervalSince(lastSent) >= 1.0 / 12 else { return }
        lastSent = Date()

        // Faint colour → white light. Otherwise the hue, richer as the strength slider goes up.
        let whiteBelow = 0.18 - intensity * 0.1
        let white = smooth.s < whiteBelow
        let (h, _, _) = Self.hsv(smooth.r, smooth.g, smooth.b)
        let shownSaturation = white ? 0 : min(1, smooth.s * (1.6 + intensity * 2.5))
        let out = Self.rgb(h, shownSaturation, 1)
        let reading = TVColor(r: out.0, g: out.1, b: out.2, brightness: max(0.12, min(1, smooth.v * 2.2)), white: white)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.color = Color(red: out.0, green: out.1, blue: out.2)
                self.onColor?(reading)
            }
        }
    }

    // MARK: Colour maths

    private static let table: [Double] = (0..<256).map { i in
        let c = Double(i) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    private static func linear(_ byte: UInt8) -> Double { table[Int(byte)] }

    static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let high = max(r, g, b), low = min(r, g, b), d = high - low
        var h = 0.0
        if d > 0 {
            if high == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if high == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, high > 0 ? d / high : 0, high)
    }

    static func rgb(_ h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
        let i = Int(h * 6) % 6, f = h * 6 - Double(Int(h * 6))
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch i {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }
}

// What the camera sees, behind the sync controls.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        if let connection = view.preview.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
