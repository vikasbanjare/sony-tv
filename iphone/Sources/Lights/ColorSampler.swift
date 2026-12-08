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

// One colour's slice of the screen, for the bar on the sync screen.
struct Share: Identifiable, Equatable {
    let id: String
    let name: String
    let color: Color
    let fraction: Double
}

// Smooths one part of the picture over time and turns it into what a light should show.
struct Smooth {
    var r = 0.0, g = 0.0, b = 0.0, s = 0.0, v = 0.0

    mutating func add(_ t: (r: Double, g: Double, b: Double, s: Double, v: Double), rate k: Double) {
        if t.s > 0.04 { // a grey picture has no real hue; keep the last one
            let (h, _, _) = ColorSampler.hsv(t.r, t.g, t.b)
            let target = ColorSampler.rgb(h, 1, 1)
            r += (target.0 - r) * k; g += (target.1 - g) * k; b += (target.2 - b) * k
        }
        s += (t.s - s) * k
        v += (t.v - v) * k
    }

    // Faint colour → white light. Otherwise the hue, richer as the strength slider goes up.
    func reading(intensity: Double) -> TVColor {
        let white = s < 0.18 - intensity * 0.1
        let (h, _, _) = ColorSampler.hsv(r, g, b)
        let out = ColorSampler.rgb(h, white ? 0 : min(1, s * (1.6 + intensity * 2.5)), 1)
        return TVColor(r: out.0, g: out.1, b: out.2, brightness: max(0.12, min(1, v * 2.2)), white: white)
    }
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

    // How much of the screen each main colour covers, for the bar on the sync screen.
    @Published private(set) var shares: [Share] = []
    // The latest colours for each part of the picture.
    @Published private(set) var scene: [Follow: TVColor] = [:]
    // Called on the main thread about 12 times a second.
    @MainActor var onScene: (([Follow: TVColor]) -> Void)?
    // 0 = colours as the camera sees them, 1 = much richer.
    var intensity: Double = 0.6
    // The box the TV should be in, in the preview's coordinates (0-1), and the preview's size.
    var box = CGRect(x: 0.06, y: 0.3, width: 0.88, height: 0.28)
    var viewSize = CGSize(width: 390, height: 844)

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "lights.camera")
    private var configured = false
    private var camera: AVCaptureDevice?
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

        // Read a 32 x 18 grid over the TV, in linear light (as the screen gives it out).
        samples.removeAll(keepingCapacity: true)
        for j in 0..<Self.rows {
            let py = frameY(box.minY + box.height * (Double(j) + 0.5) / Double(Self.rows))
            for i in 0..<Self.columns {
                let px = frameX(box.minX + box.width * (Double(i) + 0.5) / Double(Self.columns))
                let p = bytes + py * row + px * 4
                let red = Self.linear(p[2]), green = Self.linear(p[1]), blue = Self.linear(p[0])
                let (h, s, v) = Self.hsv(red, green, blue)
                samples.append(Sample(r: red, g: green, b: blue, h: h, s: s, v: v, i: i, j: j))
            }
        }
        guard !samples.isEmpty else { return }

        // Parts of the screen.
        let rows = Self.rows, columns = Self.columns
        var targets: [Follow: (r: Double, g: Double, b: Double, s: Double, v: Double)] = [:]
        targets[.whole] = Self.mix(samples)
        targets[.top] = Self.mix(samples.filter { $0.j < rows / 3 })
        targets[.bottom] = Self.mix(samples.filter { $0.j >= rows * 2 / 3 })
        targets[.left] = Self.mix(samples.filter { $0.i < columns / 4 })
        targets[.right] = Self.mix(samples.filter { $0.i >= columns * 3 / 4 })

        // The main colours: the strongest hues in the picture, each with how much of the screen it covers.
        let groups = Self.mainColours(samples)
        let slotted = placeInSlots(groups)
        let whole = targets[.whole]!
        for (slot, follow) in [Follow.main1, .main2, .main3].enumerated() {
            if let group = slotted[slot] {
                targets[follow] = (group.r, group.g, group.b, group.s, whole.v)
            } else {
                targets[follow] = whole // fewer colours on screen than lights: show the overall colour
            }
        }

        // Smooth each one, so the lights glide instead of flickering.
        var scene: [Follow: TVColor] = [:]
        for (follow, target) in targets {
            var state = smooth[follow] ?? Smooth()
            state.add(target, rate: 0.3)
            smooth[follow] = state
            scene[follow] = state.reading(intensity: intensity)
        }
        let total = Double(samples.count)
        let darkShare = Double(samples.filter { $0.v < Self.darkBelow }.count) / total
        let paleShare = Double(samples.filter { $0.v >= Self.darkBelow && $0.s < Self.paleBelow }.count) / total
        for slot in 0..<3 { shareSmooth[slot] += ((slotted[slot]?.share ?? 0) - shareSmooth[slot]) * 0.25 }
        shareSmooth[3] += (paleShare - shareSmooth[3]) * 0.25
        shareSmooth[4] += (darkShare - shareSmooth[4]) * 0.25

        guard Date().timeIntervalSince(lastSent) >= 1.0 / 12 else { return }
        lastSent = Date()
        var shown: [Share] = []
        for slot in 0..<3 {
            guard let group = slotted[slot], shareSmooth[slot] >= 0.02 else { continue }
            let (h, _, _) = Self.hsv(group.r, group.g, group.b)
            let c = Self.rgb(h, 1, 1)
            shown.append(Share(id: "c\(slot)", name: Self.name(of: h), color: Color(red: c.0, green: c.1, blue: c.2),
                               fraction: shareSmooth[slot]))
        }
        if shareSmooth[3] >= 0.02 {
            shown.append(Share(id: "pale", name: "White / grey", color: Color(white: 0.85), fraction: shareSmooth[3]))
        }
        if shareSmooth[4] >= 0.02 {
            shown.append(Share(id: "dark", name: "Dark", color: Color(white: 0.15), fraction: shareSmooth[4]))
        }
        let finished = scene
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let main = finished[.whole] { self.color = Color(red: main.r, green: main.g, blue: main.b) }
                self.shares = shown
                self.scene = finished
                self.onScene?(finished)
            }
        }
    }

    // MARK: Reading the picture

    struct Sample { var r, g, b, h, s, v: Double; var i, j: Int }
    struct Group { var r, g, b, s, share, hue: Double }

    static let columns = 32, rows = 18
    static let darkBelow = 0.015   // linear light: about 13% on the screen's own scale
    static let paleBelow = 0.22

    private var samples: [Sample] = []
    private var smooth: [Follow: Smooth] = [:]
    private var slotHues: [Double?] = [nil, nil, nil]
    private var shareSmooth = [Double](repeating: 0, count: 5)

    // The average colour of some samples, brighter and more colourful ones counting more.
    static func mix(_ part: [Sample]) -> (r: Double, g: Double, b: Double, s: Double, v: Double) {
        var r = 0.0, g = 0.0, b = 0.0, w = 0.0, light = 0.0
        for x in part {
            let weight = 0.05 + x.v * (0.5 + x.s * 3)
            r += x.r * weight; g += x.g * weight; b += x.b * weight; w += weight
            light += x.v
        }
        guard w > 0 else { return (0, 0, 0, 0, 0) }
        let (_, s, _) = hsv(r / w, g / w, b / w)
        return (r / w, g / w, b / w, s, light / Double(part.count))
    }

    // Up to three distinct colours: hues sorted into 12 bands, the strongest bands chosen (skipping
    // bands next to one already chosen, so red and orange-red don't count as two colours).
    static func mainColours(_ all: [Sample]) -> [Group] {
        var weight = [Double](repeating: 0, count: 12)
        var count = [Int](repeating: 0, count: 12)
        var r = [Double](repeating: 0, count: 12), g = r, b = r, sat = r
        for x in all where x.v >= darkBelow && x.s >= paleBelow {
            let band = min(11, Int(x.h * 12))
            let w = x.s * x.s * (0.3 + x.v)
            weight[band] += w; count[band] += 1
            r[band] += x.r * w; g[band] += x.g * w; b[band] += x.b * w; sat[band] += x.s * w
        }
        var chosen: [Int] = []
        for band in (0..<12).sorted(by: { weight[$0] > weight[$1] }) where weight[band] > 0 && chosen.count < 3 {
            if chosen.contains(where: { abs($0 - band) == 1 || abs($0 - band) == 11 }) { continue }
            chosen.append(band)
        }
        let total = Double(all.count)
        return chosen.map { band in
            var members = [band]
            for n in [(band + 11) % 12, (band + 1) % 12] where !chosen.contains(n) { members.append(n) }
            var rr = 0.0, gg = 0.0, bb = 0.0, ss = 0.0, w = 0.0, n = 0
            for m in members { rr += r[m]; gg += g[m]; bb += b[m]; ss += sat[m]; w += weight[m]; n += count[m] }
            let (h, _, _) = hsv(rr / w, gg / w, bb / w)
            return Group(r: rr / w, g: gg / w, b: bb / w, s: ss / w, share: Double(n) / total, hue: h)
        }
    }

    // Keeps each colour on the same light from frame to frame: new colours go to the slot whose last
    // colour was nearest, so two lights don't swap colours when the amounts change a little.
    private func placeInSlots(_ groups: [Group]) -> [Group?] {
        var padded: [Group?] = groups
        while padded.count < 3 { padded.append(nil) }
        func distance(_ a: Double?, _ b: Double?) -> Double {
            guard let a, let b else { return 0.2 }
            let d = abs(a - b)
            return min(d, 1 - d)
        }
        let orders = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
        var best = orders[0], bestCost = Double.infinity
        for order in orders {
            // order[slot] = which new colour goes to that slot. The biggest colour prefers the first slot.
            var cost = 0.0
            for slot in 0..<3 { cost += distance(slotHues[slot], padded[order[slot]]?.hue) }
            cost += Double(order.firstIndex(of: 0) ?? 0) * 0.02
            if cost < bestCost { bestCost = cost; best = order }
        }
        let result = (0..<3).map { padded[best[$0]] }
        for slot in 0..<3 where result[slot] != nil { slotHues[slot] = result[slot]?.hue }
        return result
    }

    static func name(of hue: Double) -> String {
        let d = hue * 360
        switch d {
        case ..<15: return "Red"
        case ..<40: return "Orange"
        case ..<68: return "Yellow"
        case ..<160: return "Green"
        case ..<195: return "Cyan"
        case ..<255: return "Blue"
        case ..<290: return "Purple"
        case ..<335: return "Pink"
        default: return "Red"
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
