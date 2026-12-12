import AVFoundation
import SwiftUI
import UIKit
import Vision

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
    // Easy on the eyes in a dark room: a white or very pale picture never turns the lights bright
    // white. White is warm (see LightBus.apply) and held to 40%; pale colours to 60%.
    func reading(intensity: Double) -> TVColor {
        let white = s < 0.18 - intensity * 0.1
        let (h, _, _) = ColorSampler.hsv(r, g, b)
        let out = ColorSampler.rgb(h, white ? 0 : min(1, s * (1.6 + intensity * 2.5)), 1)
        let cap = white ? 0.4 : (s < 0.35 ? 0.6 : 1)
        return TVColor(r: out.0, g: out.1, b: out.2, brightness: max(0.12, min(cap, pow(v, 0.45) * 1.1)), white: white)
    }
}

// Reads the TV's colour through the iPhone's back camera. The TV won't share its picture (Netflix and
// the rest block screen capture), so the camera is the colour sensor.
//
// To know exactly where the screen is and what its colours look like to this camera, our TV home
// screen app flashes the whole screen for about two seconds when sync starts: black, white, black,
// white, red, green, blue (RemoteService.java, "flash"). With the camera's exposure and white balance
// held still:
//   - the screen is every part of the picture that swings from black to white (the room barely
//     changes), so its outline is exact, wherever the iPhone sits and whatever is playing;
//   - pure red, green and blue on this TV, as this camera sees them, give a 3 x 3 colour correction,
//     so what's read is the colour the TV is showing, not the camera's idea of it. White too bright
//     for the camera (burnt out)? It flashes again a little darker.
// With Auto track on it then keeps finding the screen several times a second as the region of the
// picture that glows and keeps changing (the room is darker and still), so the outline follows the TV
// when the iPhone moves, whatever is playing. With Auto track off it zooms in on the TV and the outline
// stays put. If the TV app can't be reached, it falls back to Apple's rectangle detection, and you can tap
// the TV to pick it.
final class ColorSampler: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published private(set) var color = Color.black
    @Published private(set) var running = false
    @Published private(set) var denied = false
    // How much of the screen each main colour covers, for the bar on the sync screen.
    @Published private(set) var shares: [Share] = []
    // The latest colours for each part of the picture.
    @Published private(set) var scene: [Follow: TVColor] = [:]
    // Called on the main thread about 15 times a second.
    @MainActor var onScene: (([Follow: TVColor]) -> Void)?
    // 0 = colours as they are, 1 = much richer.
    var intensity: Double = 0.6

    // The TV's screen in the camera picture: its corners (top left, top right, bottom right, bottom
    // left), each 0-1 across and down the picture. nil while looking for it.
    @Published private(set) var screen: [CGPoint]?
    @Published private(set) var looking = true
    @Published private(set) var lost = false          // not found: reading the middle of the picture
    @Published private(set) var calibrated = false    // colours corrected by the TV's own flash
    @Published private(set) var frameSize = CGSize(width: 480, height: 640)
    @Published private(set) var hint: String?
    // Follow the TV as the iPhone moves. Off: the outline stays where it was found.
    @Published var autoTrack = UserDefaults.standard.object(forKey: "autoTrack") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoTrack, forKey: "autoTrack")
            let on = autoTrack
            queue.async {
                self.tracking = on
                self.misses = 0
                // Following needs the whole picture: undo the zoom, keeping the outline where it is.
                if on, let quad = self.quad, self.zoomFactor > 1 {
                    let z = self.zoomFactor
                    self.quad = quad.map { CGPoint(x: 0.5 + ($0.x - 0.5) / z, y: 0.5 + ($0.y - 0.5) / z) }
                    self.setZoom(1)
                }
            }
        }
    }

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

    private func begin() {
        queue.async {
            if !self.configured { self.configure() }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.running = self.session.isRunning
                    self.findAgain()
                }
            }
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
        // Upright frames, the same way round as the preview, so the outline lines up.
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        session.commitConfiguration()
        configured = true
    }

    // MARK: Finding the TV

    // Find the TV (again): flash it, or fall back to looking for a rectangle.
    @MainActor
    func findAgain() {
        run += 1
        looking = true
        lost = false
        screen = nil
        hint = nil
        queue.async {
            self.quad = nil
            self.correction = nil
            self.recording = false
            self.readMiddle = false
            self.wantRectangle = nil
            self.setZoom(1)
            self.autoExposure()
        }
        calibrated = false
        calibrate(attempt: 0, run: run)
    }

    // You tapped the TV on the screen: this point (0-1 of the camera picture as it's shown now).
    @MainActor
    func pick(at point: CGPoint) {
        run += 1
        looking = true
        lost = false
        screen = nil
        hint = nil
        queue.async {
            let z = self.zoomFactor
            self.quad = nil
            self.readMiddle = false
            self.setZoom(1)
            self.wantRectangle = CGPoint(x: 0.5 + (point.x - 0.5) / z, y: 0.5 + (point.y - 0.5) / z)
            self.rectangleWait = 4
        }
    }

    @MainActor private var run = 0

    @MainActor
    private func calibrate(attempt: Int, run: Int) {
        Task { @MainActor in
            // Let the exposure settle on the picture first (and after a darker retry).
            try? await Task.sleep(for: .milliseconds(attempt == 0 ? 900 : 400))
            guard run == self.run else { return }
            await self.onQueue {
                self.lockExposure(darker: attempt > 0)
                self.frames.removeAll(keepingCapacity: true)
                self.recording = true
            }
            let helper = TVHelper()
            helper.host = (UserDefaults.standard.string(forKey: "host") ?? "192.168.1.50").trimmingCharacters(in: .whitespaces)
            let flashed = (try? await helper.flash()) ?? false
            guard run == self.run else { return }
            guard flashed else {
                await self.onQueue { self.recording = false; self.wantRectangle = CGPoint(x: -1, y: -1) }
                self.hint = "Couldn't reach the TV app, so this is a guess. Tap the TV if it's wrong"
                return
            }
            try? await Task.sleep(for: .milliseconds(2800))
            guard run == self.run else { return }
            let result: Calibration? = await withCheckedContinuation { done in
                self.queue.async {
                    self.recording = false
                    done.resume(returning: self.analyse())
                }
            }
            guard run == self.run else { return }
            if let result, result.clipped, attempt == 0 {
                self.calibrate(attempt: 1, run: run)
            } else if let result {
                self.queue.async {
                    self.correction = (result.inverse, result.black)
                    self.lock(result.corners)
                }
                self.calibrated = true
            } else {
                await self.onQueue { self.wantRectangle = CGPoint(x: -1, y: -1) }
                self.hint = "Couldn't see the TV flash. Make sure the whole TV is in view"
            }
        }
    }

    private func onQueue(_ work: @escaping () -> Void) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async { work(); done.resume() }
        }
    }

    // The camera's own exposure (a little dark, so the screen isn't burnt out), white balance held at
    // daylight (6500 K, what TVs are made to) so a blue scene stays blue.
    private func autoExposure() {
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
        camera.setExposureTargetBias(max(camera.minExposureTargetBias, -2), completionHandler: nil)
        if camera.isLowLightBoostSupported { camera.automaticallyEnablesLowLightBoostWhenAvailable = false }
    }

    // Holds the exposure where it is (or 2.5 times darker), so the flash and the picture after it are
    // measured the same way.
    private func lockExposure(darker: Bool) {
        guard let camera, (try? camera.lockForConfiguration()) != nil else { return }
        defer { camera.unlockForConfiguration() }
        if !darker {
            if camera.isExposureModeSupported(.locked) { camera.exposureMode = .locked }
            return
        }
        guard camera.isExposureModeSupported(.custom) else { return }
        let format = camera.activeFormat
        let wanted = camera.iso * 0.4
        let iso = max(format.minISO, wanted)
        var duration = camera.exposureDuration
        if wanted < format.minISO {
            duration = CMTimeMultiplyByFloat64(duration, multiplier: Float64(wanted / format.minISO))
            if CMTimeCompare(duration, format.minExposureDuration) < 0 { duration = format.minExposureDuration }
        }
        camera.setExposureModeCustom(duration: duration, iso: iso, completionHandler: nil)
    }

    // Sets the camera's zoom (1 = none, at most 4) and says what it became.
    @discardableResult
    private func setZoom(_ factor: CGFloat) -> CGFloat? {
        guard let camera, (try? camera.lockForConfiguration()) != nil else { return nil }
        let z = max(1, min(min(4, camera.activeFormat.videoMaxZoomFactor), factor))
        camera.videoZoomFactor = z
        camera.unlockForConfiguration()
        zoomFactor = z
        return z
    }

    // Uses these corners (of the unzoomed picture) and zooms in on them, keeping the whole TV in view.
    private func lock(_ found: [CGPoint]) {
        var corners = found
        let box = Self.bounds(found)
        let reach = max(0.5 - box.minX, box.maxX - 0.5, 0.5 - box.minY, box.maxY - 0.5)
        let z = max(1, min(0.46 / max(0.05, Double(reach)), 0.8 / max(0.05, Double(box.width))))
        if !tracking, z > 1.15, let applied = setZoom(CGFloat(z)) {
            corners = found.map { CGPoint(x: 0.5 + ($0.x - 0.5) * applied, y: 0.5 + ($0.y - 0.5) * applied) }
        }
        quad = corners
        misses = 0
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.screen = corners
                self.looking = false
                self.lost = false
                if self.hint == "Can't see the TV. Keep it in view" { self.hint = nil }
            }
        }
    }

    // MARK: The flash

    struct Calibration {
        var corners: [CGPoint]
        var inverse: [Double]                    // 3 x 3, camera colour → the TV's own colour
        var black: (Double, Double, Double)
        var clipped: Bool
    }

    private static let gw = 48, gh = 64          // cells across and down the upright picture
    private static let taps: [(Float, Float)] = [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)]
    private static let middle = [CGPoint(x: 0.1, y: 0.3), CGPoint(x: 0.9, y: 0.3),
                                 CGPoint(x: 0.9, y: 0.6), CGPoint(x: 0.1, y: 0.6)]

    private var quad: [CGPoint]?
    private var correction: (inverse: [Double], black: (Double, Double, Double))?
    private var recording = false
    private var readMiddle = false               // not found: read the middle of the picture
    private var frames: [[Float]] = []
    private var wantRectangle: CGPoint?          // (-1, -1): the best rectangle anywhere
    private var rectangleWait = 0
    private var zoomFactor: CGFloat = 1
    private var frameNote = CGSize.zero

    // Following the TV (on the camera queue): per cell, how bright it is and how much it changes.
    private var tracking = UserDefaults.standard.object(forKey: "autoTrack") as? Bool ?? true
    private var glow: [Float] = []
    private var change: [Float] = []
    private var lastLuma: [Float] = []
    private var trackTick = 0
    private var misses = 0

    // The colour (linear light) of each cell of one frame: r, g, b per cell.
    private func grid(_ bytes: UnsafeMutablePointer<UInt8>, row: Int, width: Int, height: Int) -> [Float] {
        let gw = Self.gw, gh = Self.gh
        var out = [Float](repeating: 0, count: gw * gh * 3)
        for j in 0..<gh {
            for i in 0..<gw {
                var r: Float = 0, g: Float = 0, b: Float = 0
                for (dx, dy) in Self.taps {
                    let px = min(width - 1, Int((Float(i) + dx) / Float(gw) * Float(width)))
                    let py = min(height - 1, Int((Float(j) + dy) / Float(gh) * Float(height)))
                    let p = bytes + py * row + px * 4
                    b += Self.linearF[Int(p[0])]; g += Self.linearF[Int(p[1])]; r += Self.linearF[Int(p[2])]
                }
                let k = (j * gw + i) * 3
                out[k] = r / 4; out[k + 1] = g / 4; out[k + 2] = b / 4
            }
        }
        return out
    }

    // Where the screen is, and its colours, from the recorded flash. nil if no flash was seen.
    private func analyse() -> Calibration? {
        let cells = Self.gw * Self.gh
        guard frames.count >= 20 else { return nil }
        func luma(_ f: [Float], _ k: Int) -> Float { 0.2126 * f[k * 3] + 0.7152 * f[k * 3 + 1] + 0.0722 * f[k * 3 + 2] }

        // How far each cell swings over the flash. The screen goes from black to full white; the room,
        // lit a little by it, swings far less.
        var swing = [Float](repeating: 0, count: cells)
        for k in 0..<cells {
            var low = Float.greatestFiniteMagnitude, high: Float = 0
            for f in frames { let l = luma(f, k); low = min(low, l); high = max(high, l) }
            swing[k] = high - low
        }
        let top = swing.sorted()[Int(Double(cells) * 0.995)]
        guard top > 0.08 else { return nil }
        let on = swing.map { $0 >= top * 0.35 }
        let screenCells = Self.biggestPatch(on, gw: Self.gw, gh: Self.gh)
        guard screenCells.count >= 12,
              let corners = Self.fittedCorners(screenCells),
              Self.convex(corners) else { return nil }
        let inside = Self.cellsInside(corners, gw: Self.gw, gh: Self.gh).count
        guard inside > 0, Double(screenCells.count) / Double(inside) >= 0.6 else { return nil }

        // The screen's colour in each frame, away from its edges.
        let set = Set(screenCells)
        var core = screenCells.filter { k in
            let i = k % Self.gw
            return set.contains(k - Self.gw) && set.contains(k + Self.gw)
                && i > 0 && i < Self.gw - 1 && set.contains(k - 1) && set.contains(k + 1)
        }
        if core.isEmpty { core = screenCells }
        let means: [(Double, Double, Double)] = frames.map { f in
            var r = 0.0, g = 0.0, b = 0.0
            for k in core { r += Double(f[k * 3]); g += Double(f[k * 3 + 1]); b += Double(f[k * 3 + 2]) }
            let n = Double(core.count)
            return (r / n, g / n, b / n)
        }
        // Each test colour: the frames that show it most (a frame caught mid-change shows it less).
        func strongest(_ score: ((Double, Double, Double)) -> Double) -> (Double, Double, Double) {
            let scores = means.map(score)
            let best = scores.max() ?? 0, worst = scores.min() ?? 0
            let picked = means.indices.filter { scores[$0] >= best - (best - worst) * 0.08 }
            let n = Double(picked.count)
            return (picked.reduce(0) { $0 + means[$1].0 } / n, picked.reduce(0) { $0 + means[$1].1 } / n,
                    picked.reduce(0) { $0 + means[$1].2 } / n)
        }
        let black = strongest { -($0.0 + $0.1 + $0.2) }
        let white = strongest { $0.0 + $0.1 + $0.2 }
        let red = strongest { ($0.0 - black.0) - ($0.1 - black.1) - ($0.2 - black.2) }
        let green = strongest { ($0.1 - black.1) - ($0.0 - black.0) - ($0.2 - black.2) }
        let blue = strongest { ($0.2 - black.2) - ($0.0 - black.0) - ($0.1 - black.1) }
        let clipped = max(white.0, white.1, white.2) > 0.9

        // Camera colour = M x TV colour + black, with M's columns the camera's view of pure red, green
        // and blue. If those don't add up to the white it saw (a frame was missed), use white alone.
        let w = (white.0 - black.0, white.1 - black.1, white.2 - black.2)
        let m = [red.0 - black.0, green.0 - black.0, blue.0 - black.0,
                 red.1 - black.1, green.1 - black.1, blue.1 - black.1,
                 red.2 - black.2, green.2 - black.2, blue.2 - black.2]
        let sums = (m[0] + m[1] + m[2], m[3] + m[4] + m[5], m[6] + m[7] + m[8])
        let adds = [sums.0 / max(1e-4, w.0), sums.1 / max(1e-4, w.1), sums.2 / max(1e-4, w.2)].allSatisfy { $0 > 0.6 && $0 < 1.6 }
        let pure = m[0] > m[3] && m[0] > m[6] && m[4] > m[1] && m[4] > m[7] && m[8] > m[2] && m[8] > m[5]
        let inverse = (adds && pure ? Self.inverse(m) : nil)
            ?? [1 / max(1e-4, w.0), 0, 0, 0, 1 / max(1e-4, w.1), 0, 0, 0, 1 / max(1e-4, w.2)]
        return Calibration(corners: corners, inverse: inverse, black: black, clipped: clipped)
    }

    // MARK: Without the flash

    // The best screen-like rectangle (containing the point, if there is one), else a box there.
    private func findRectangle(_ point: CGPoint, frame: [Float], pixels: CVPixelBuffer) {
        let gw = Self.gw, gh = Self.gh
        let luma = (0..<(gw * gh)).map { k in
            0.2126 * Double(frame[k * 3]) + 0.7152 * Double(frame[k * 3 + 1]) + 0.0722 * Double(frame[k * 3 + 2])
        }
        let anywhere = point.x < 0
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.2
        request.maximumAspectRatio = 1
        request.minimumSize = 0.08
        request.quadratureTolerance = 35
        request.minimumConfidence = 0.4
        request.maximumObservations = 10
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([request])
        // Vision counts up from the bottom; the picture counts down from the top.
        let found = (request.results ?? []).map { rect in
            [rect.topLeft, rect.topRight, rect.bottomRight, rect.bottomLeft].map { CGPoint(x: $0.x, y: 1 - $0.y) }
        }
        // First choice: the glowing patch (the whole screen), with Vision's corners if one of its
        // rectangles matches that patch's outline (they're more exact).
        let lumaF = luma.map { Float($0) }
        if let patch = Self.screenPatch(glow: lumaF, change: change.count == lumaF.count ? change : [],
                                        near: nil, point: anywhere ? nil : point) {
            let box = Self.bounds(patch)
            let match = found.map { ($0, Self.overlap(Self.bounds($0), box)) }.max { $0.1 < $1.1 }
            lock(match.map { $0.1 > 0.8 } == true ? match!.0 : patch)
            return
        }
        var winner: [CGPoint]?
        var best = 0.0
        for corners in found where anywhere || Self.contains(corners, point) {
            if let rating = Self.rate(corners, luma: luma, need: anywhere ? 1.3 : 1.1), rating > best {
                best = rating
                winner = corners
            }
        }
        if let winner {
            lock(winner)
        } else if !anywhere {
            lock([CGPoint(x: point.x - 0.2, y: point.y - 0.08), CGPoint(x: point.x + 0.2, y: point.y - 0.08),
                  CGPoint(x: point.x + 0.2, y: point.y + 0.08), CGPoint(x: point.x - 0.2, y: point.y + 0.08)])
        } else {
            readMiddle = true
            DispatchQueue.main.async {
                self.looking = false
                self.lost = true
            }
        }
    }

    // How much these corners look like a glowing screen (brighter than the ring around them); nil if not.
    private static func rate(_ corners: [CGPoint], luma: [Double], need: Double) -> Double? {
        guard convex(corners) else { return nil }
        let area = Double(abs(shoelace(corners)))
        guard area >= 0.01, area <= 0.6 else { return nil }
        let inside = Set(cellsInside(corners, gw: gw, gh: gh))
        guard inside.count >= 4 else { return nil }
        let outer = bounds(corners).insetBy(dx: -bounds(corners).width / 3, dy: -bounds(corners).height / 3)
        let ring = (0..<(gw * gh)).filter { k in
            !inside.contains(k) && outer.contains(CGPoint(x: (Double(k % gw) + 0.5) / Double(gw), y: (Double(k / gw) + 0.5) / Double(gh)))
        }
        guard !ring.isEmpty else { return nil }
        func mean(_ cells: [Int]) -> Double { cells.reduce(0) { $0 + luma[$1] } / Double(cells.count) }
        let contrast = (mean(Array(inside)) + 0.01) / (mean(ring) + 0.01)
        return contrast >= need ? contrast * pow(area, 0.25) : nil
    }


    // MARK: Following the TV

    // Keeps, per cell, a running average of its brightness and of how much it changes frame to frame;
    // three times a second finds the screen from them and glides the outline to it.
    private func follow(_ frame: [Float]) {
        let n = Self.gw * Self.gh
        var luma = [Float](repeating: 0, count: n)
        for k in 0..<n { luma[k] = 0.2126 * frame[k * 3] + 0.7152 * frame[k * 3 + 1] + 0.0722 * frame[k * 3 + 2] }
        if glow.count != n { glow = luma; change = [Float](repeating: 0, count: n); lastLuma = luma; return }
        for k in 0..<n {
            glow[k] += (luma[k] - glow[k]) * 0.08
            change[k] += (abs(luma[k] - lastLuma[k]) - change[k]) * 0.08
        }
        lastLuma = luma
        trackTick += 1
        guard trackTick % 10 == 0, quad != nil || readMiddle else { return }
        guard let found = Self.screenPatch(glow: glow, change: change, near: quad, point: nil) else {
            misses += 1
            if misses == 6 { DispatchQueue.main.async { self.hint = "Can't see the TV. Keep it in view" } }
            return
        }
        if misses >= 6 { DispatchQueue.main.async { if self.hint == "Can't see the TV. Keep it in view" { self.hint = nil } } }
        misses = 0
        guard let current = quad else {
            // Was reading the middle of the picture: the TV is visible now.
            readMiddle = false
            quad = found
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.screen = found
                    self.lost = false
                }
            }
            return
        }
        // Big jump (the iPhone moved): go most of the way at once; otherwise glide.
        let jump = zip(current, found).map { abs($0.x - $1.x) + abs($0.y - $1.y) }.max() ?? 0
        guard jump > 0.006 else { return }
        let k: CGFloat = jump > 0.08 ? 0.7 : 0.35
        let moved = zip(current, found).map { CGPoint(x: $0.x + ($1.x - $0.x) * k, y: $0.y + ($1.y - $0.y) * k) }
        quad = moved
        DispatchQueue.main.async { MainActor.assumeIsolated { self.screen = moved } }
    }

    // The screen on the grid: cells clearly brighter than the rest (Otsu's split of the brightness),
    // plus dimmer cells that keep changing (dark scenes), joined up; the best patch is the biggest and
    // busiest one, preferring the one near the last outline or containing the tapped point.
    private static func screenPatch(glow linear: [Float], change: [Float], near: [CGPoint]?, point: CGPoint?) -> [CGPoint]? {
        let n = gw * gh
        guard linear.count == n else { return nil }
        // Split on brightness as the eye sees it, so dim parts of the picture still count as screen.
        let glow = linear.map { pow(max(0, $0), 1 / 2.2) }
        let split = otsu(glow)
        guard split > 0.05 else { return nil }
        let busy = change.count == n ? max(0.004, change.sorted()[Int(Double(n) * 0.9)] * 0.5) : Float.infinity
        var on = (0..<n).map { k in glow[k] >= split * 0.6 || (change.count == n && change[k] >= busy && glow[k] >= split * 0.3) }
        // Close small gaps (dark parts of the picture, subtitles) so the screen stays one patch.
        var grown = on
        for k in 0..<n where !on[k] {
            let i = k % gw, j = k / gw
            var count = 0
            for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let ni = i + di, nj = j + dj
                if ni >= 0, nj >= 0, ni < gw, nj < gh, on[nj * gw + ni] { count += 1 }
            }
            if count >= 2 { grown[k] = true }
        }
        on = grown
        let nearCells = near.map { Set(cellsInside($0, gw: gw, gh: gh)) } ?? []
        var seen = [Bool](repeating: false, count: n)
        var best: [Int] = []
        var bestScore = 0.0
        for start in 0..<n where on[start] && !seen[start] {
            var cells: [Int] = []
            var stack = [start]
            seen[start] = true
            while let k = stack.popLast() {
                cells.append(k)
                let i = k % gw, j = k / gw
                for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let ni = i + di, nj = j + dj
                    guard ni >= 0, nj >= 0, ni < gw, nj < gh else { continue }
                    let m = nj * gw + ni
                    if on[m] && !seen[m] { seen[m] = true; stack.append(m) }
                }
            }
            guard cells.count >= 24 else { continue }
            if let point {
                let pk = min(gh - 1, Int(point.y * Double(gh))) * gw + min(gw - 1, Int(point.x * Double(gw)))
                if !cells.contains(pk) { continue }
            }
            let activity = change.count == n ? Double(cells.reduce(Float(0)) { $0 + change[$1] }) / Double(cells.count) : 0
            let shared = nearCells.isEmpty ? 0 : Double(cells.filter { nearCells.contains($0) }.count) / Double(max(1, nearCells.count))
            let score = Double(cells.count) * (1 + activity * 60) * (1 + 2 * shared)
            if score > bestScore { bestScore = score; best = cells }
        }
        guard !best.isEmpty, let corners = fittedCorners(best), convex(corners),
              !corners.contains(where: { $0.x < -0.1 || $0.x > 1.1 || $0.y < -0.1 || $0.y > 1.1 }) else { return nil }
        let area = Double(abs(shoelace(corners)))
        return area >= 0.015 && area <= 0.95 ? corners : nil
    }

    // The patch's four edges as straight lines fitted to its outline (ignoring ragged bits), and their
    // crossings as the corners. Holes and bumps in the patch don't move them.
    private static func fittedCorners(_ cells: [Int]) -> [CGPoint]? {
        var rows: [Int: (Int, Int)] = [:], cols: [Int: (Int, Int)] = [:]
        for k in cells {
            let x = k % gw, y = k / gw
            rows[y] = rows[y].map { (min($0.0, x), max($0.1, x)) } ?? (x, x)
            cols[x] = cols[x].map { (min($0.0, y), max($0.1, y)) } ?? (y, y)
        }
        func middle(_ keys: [Int]) -> [Int] {
            let sorted = keys.sorted()
            guard let a = sorted.first, let b = sorted.last else { return [] }
            let span = Double(b - a)
            let kept = sorted.filter { Double($0) >= Double(a) + 0.15 * span && Double($0) <= Double(b) - 0.15 * span }
            return kept.count >= 3 ? kept : sorted
        }
        let ys = middle(Array(rows.keys)), xs = middle(Array(cols.keys))
        guard ys.count >= 3, xs.count >= 3,
              let left = fit(ys.map { (Double($0) + 0.5, Double(rows[$0]!.0)) }),
              let right = fit(ys.map { (Double($0) + 0.5, Double(rows[$0]!.1 + 1)) }),
              let top = fit(xs.map { (Double($0) + 0.5, Double(cols[$0]!.0)) }),
              let bottom = fit(xs.map { (Double($0) + 0.5, Double(cols[$0]!.1 + 1)) }) else { return nil }
        // Side lines are x = a·y + b, top and bottom y = a·x + b.
        func meet(_ v: (Double, Double), _ h: (Double, Double)) -> CGPoint? {
            let d = 1 - h.0 * v.0
            guard abs(d) > 0.01 else { return nil }
            let y = (h.0 * v.1 + h.1) / d
            let x = v.0 * y + v.1
            return CGPoint(x: x / Double(gw), y: y / Double(gh))
        }
        guard let a = meet(left, top), let b = meet(right, top), let c = meet(right, bottom), let d = meet(left, bottom)
        else { return nil }
        return [a, b, c, d]
    }

    // A straight line v = a·u + b through the points, fitted again without the worst quarter, twice.
    private static func fit(_ points: [(Double, Double)]) -> (Double, Double)? {
        func solve(_ p: [(Double, Double)]) -> (Double, Double)? {
            let n = Double(p.count)
            let su = p.reduce(0) { $0 + $1.0 }, sv = p.reduce(0) { $0 + $1.1 }
            let suu = p.reduce(0) { $0 + $1.0 * $1.0 }, suv = p.reduce(0) { $0 + $1.0 * $1.1 }
            let den = n * suu - su * su
            guard abs(den) > 1e-9 else { return nil }
            let a = (n * suv - su * sv) / den
            return (a, (sv - a * su) / n)
        }
        guard var line = solve(points) else { return nil }
        var kept = points
        for _ in 0..<2 {
            let misses = kept.map { abs($0.1 - (line.0 * $0.0 + line.1)) }
            let cut = misses.sorted()[Int(Double(misses.count - 1) * 0.75)]
            let next = zip(kept, misses).filter { $0.1 <= cut + 1e-9 }.map { $0.0 }
            guard next.count >= 3, let better = solve(next) else { break }
            kept = next
            line = better
        }
        return line
    }

    // Otsu's threshold: the brightness that best splits the cells into dark and bright.
    private static func otsu(_ values: [Float]) -> Float {
        let top = max(0.0001, values.max() ?? 0)
        var histogram = [Double](repeating: 0, count: 64)
        for v in values { histogram[min(63, Int(v / top * 63))] += 1 }
        let total = Double(values.count)
        let sum = histogram.enumerated().reduce(0.0) { $0 + Double($1.offset) * $1.element }
        var weightLow = 0.0, sumLow = 0.0, best = 0.0, split = 0
        for t in 0..<64 {
            weightLow += histogram[t]
            guard weightLow > 0, weightLow < total else { continue }
            sumLow += Double(t) * histogram[t]
            let meanLow = sumLow / weightLow, meanHigh = (sum - sumLow) / (total - weightLow)
            let between = weightLow * (total - weightLow) * (meanLow - meanHigh) * (meanLow - meanHigh)
            if between > best { best = between; split = t }
        }
        return Float(split + 1) / 63 * top
    }

    // How much two boxes overlap (intersection over union).
    private static func overlap(_ a: CGRect, _ b: CGRect) -> Double {
        let i = a.intersection(b)
        guard !i.isNull else { return 0 }
        let inter = Double(i.width * i.height)
        return inter / max(0.0001, Double(a.width * a.height + b.width * b.height) - inter)
    }

    // MARK: Each frame

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        let row = CVPixelBufferGetBytesPerRow(pixels)
        let bytes = base.assumingMemoryBound(to: UInt8.self)

        let size = CGSize(width: width, height: height)
        if frameNote != size {
            frameNote = size
            DispatchQueue.main.async { self.frameSize = size }
        }
        if recording {
            frames.append(grid(bytes, row: row, width: width, height: height))
            return
        }
        if let point = wantRectangle {
            if rectangleWait > 0 { rectangleWait -= 1; return }
            wantRectangle = nil
            findRectangle(point, frame: grid(bytes, row: row, width: width, height: height), pixels: pixels)
            return
        }
        guard quad != nil || readMiddle else { return }
        if tracking { follow(grid(bytes, row: row, width: width, height: height)) }
        read(bytes, row: row, width: Double(width), height: Double(height))
    }

    // Reads a 32 x 18 grid over the screen and turns it into colours for the lights.
    private func read(_ bytes: UnsafeMutablePointer<UInt8>, row: Int, width: Double, height: Double) {
        let c = (quad ?? Self.middle).map { (x: Double($0.x), y: Double($0.y)) }
        let tl = c[0], tr = c[1], br = c[2], bl = c[3]
        samples.removeAll(keepingCapacity: true)
        for j in 0..<Self.rows {
            let down = 0.05 + 0.9 * (Double(j) + 0.5) / Double(Self.rows)
            for i in 0..<Self.columns {
                // Between the four corners, kept a little in from the edges to miss the frame.
                let across = 0.04 + 0.92 * (Double(i) + 0.5) / Double(Self.columns)
                let topX = tl.x + (tr.x - tl.x) * across, topY = tl.y + (tr.y - tl.y) * across
                let lowX = bl.x + (br.x - bl.x) * across, lowY = bl.y + (br.y - bl.y) * across
                let x = topX + (lowX - topX) * down, y = topY + (lowY - topY) * down
                let px = Int(max(0, min(width - 1, x * width)))
                let py = Int(max(0, min(height - 1, y * height)))
                let p = bytes + py * row + px * 4
                var red = Self.table[Int(p[2])], green = Self.table[Int(p[1])], blue = Self.table[Int(p[0])]
                if let fix = correction {
                    let m = fix.inverse, k = fix.black
                    // The colour the TV is showing, from what the camera saw.
                    let r0 = red - k.0, g0 = green - k.1, b0 = blue - k.2
                    red = max(0, min(1, m[0] * r0 + m[1] * g0 + m[2] * b0))
                    green = max(0, min(1, m[3] * r0 + m[4] * g0 + m[5] * b0))
                    blue = max(0, min(1, m[6] * r0 + m[7] * g0 + m[8] * b0))
                }
                let (h, s, v) = Self.hsv(red, green, blue)
                samples.append(Sample(r: red, g: green, b: blue, h: h, s: s, v: v, i: i, j: j))
            }
        }

        // Parts of the screen.
        let rows = Self.rows, columns = Self.columns
        var targets: [Follow: (r: Double, g: Double, b: Double, s: Double, v: Double)] = [:]
        targets[.whole] = Self.mix(samples)
        targets[.top] = Self.mix(samples.filter { $0.j < rows / 3 })
        targets[.bottom] = Self.mix(samples.filter { $0.j >= rows * 2 / 3 })
        targets[.left] = Self.mix(samples.filter { $0.i < columns / 4 })
        targets[.right] = Self.mix(samples.filter { $0.i >= columns * 3 / 4 })

        // The main colours: the strongest hues in the picture, each with how much of the screen it covers.
        let slotted = placeInSlots(Self.mainColours(samples))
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
            state.add(target, rate: 0.35)
            smooth[follow] = state
            scene[follow] = state.reading(intensity: intensity)
        }
        let total = Double(samples.count)
        let darkShare = Double(samples.filter { $0.v < Self.darkBelow }.count) / total
        let paleShare = Double(samples.filter { $0.v >= Self.darkBelow && $0.s < Self.paleBelow }.count) / total
        for slot in 0..<3 { shareSmooth[slot] += ((slotted[slot]?.share ?? 0) - shareSmooth[slot]) * 0.25 }
        shareSmooth[3] += (paleShare - shareSmooth[3]) * 0.25
        shareSmooth[4] += (darkShare - shareSmooth[4]) * 0.25

        guard Date().timeIntervalSince(lastSent) >= 1.0 / 15 else { return }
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

    // MARK: Shapes on the grid

    private static func biggestPatch(_ on: [Bool], gw: Int, gh: Int) -> [Int] {
        var seen = [Bool](repeating: false, count: gw * gh)
        var best: [Int] = []
        for start in on.indices where on[start] && !seen[start] {
            var found: [Int] = []
            var stack = [start]
            seen[start] = true
            while let k = stack.popLast() {
                found.append(k)
                let i = k % gw, j = k / gw
                for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let ni = i + di, nj = j + dj
                    guard ni >= 0, nj >= 0, ni < gw, nj < gh else { continue }
                    let n = nj * gw + ni
                    if on[n] && !seen[n] { seen[n] = true; stack.append(n) }
                }
            }
            if found.count > best.count { best = found }
        }
        return best
    }

    private static func cellsInside(_ corners: [CGPoint], gw: Int, gh: Int) -> [Int] {
        (0..<(gw * gh)).filter { k in
            contains(corners, CGPoint(x: (Double(k % gw) + 0.5) / Double(gw), y: (Double(k / gw) + 0.5) / Double(gh)))
        }
    }

    // Whether a point is inside four corners (going round in order).
    private static func contains(_ c: [CGPoint], _ p: CGPoint) -> Bool {
        var sign = 0.0
        for n in 0..<c.count {
            let a = c[n], b = c[(n + 1) % c.count]
            let cross = Double((b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x))
            if cross == 0 { continue }
            if sign == 0 { sign = cross } else if (cross > 0) != (sign > 0) { return false }
        }
        return true
    }

    private static func convex(_ c: [CGPoint]) -> Bool {
        guard c.count == 4 else { return false }
        var sign = 0.0
        for n in 0..<4 {
            let a = c[n], b = c[(n + 1) % 4], d = c[(n + 2) % 4]
            let cross = Double((b.x - a.x) * (d.y - b.y) - (b.y - a.y) * (d.x - b.x))
            if cross == 0 { return false }
            if sign == 0 { sign = cross } else if (cross > 0) != (sign > 0) { return false }
        }
        return true
    }

    private static func shoelace(_ c: [CGPoint]) -> CGFloat {
        var sum: CGFloat = 0
        for n in 0..<c.count {
            let a = c[n], b = c[(n + 1) % c.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum / 2
    }

    private static func bounds(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0),
                      height: (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    private static func inverse(_ m: [Double]) -> [Double]? {
        let a = m[0], b = m[1], c = m[2], d = m[3], e = m[4], f = m[5], g = m[6], h = m[7], i = m[8]
        let c00 = e * i - f * h, c01 = -(d * i - f * g), c02 = d * h - e * g
        let det = a * c00 + b * c01 + c * c02
        guard abs(det) > 1e-9 else { return nil }
        let c10 = -(b * i - c * h), c11 = a * i - c * g, c12 = -(a * h - b * g)
        let c20 = b * f - c * e, c21 = -(a * f - c * d), c22 = a * e - b * d
        return [c00, c10, c20, c01, c11, c21, c02, c12, c22].map { $0 / det }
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
        switch hue * 360 {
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
    private static let linearF: [Float] = table.map { Float($0) }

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
