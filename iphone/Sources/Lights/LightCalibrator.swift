import AVFoundation
import SwiftUI

// Measures how one light really shows red, green and blue, with the iPhone's camera, so colours sent to
// it come out as meant. Colour bulbs differ: the green LED is usually far brighter than red and blue,
// and the "red" or "blue" LED is not the TV's red or blue, so the same numbers look different on the TV,
// on a WiZ bulb and on a Yeelight.
//
// You point the camera at the wall or ceiling the light shines on. The light goes white (the camera
// sets its exposure and white balance on that, then holds them), off (the room on its own), then pure
// red, green and blue. What the camera sees for each, minus the room, gives a 3 x 3 matrix: how much of
// each colour the camera sees per LED. Its inverse turns a wanted colour into LED levels.
final class LightCalibrator: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Phase: Equatable { case ready, measuring(String), done, failed(String) }

    @Published private(set) var phase = Phase.ready
    @Published private(set) var denied = false
    let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "lights.calibrate")
    private var camera: AVCaptureDevice?
    private var configured = false
    // Running sum of the middle of the picture (linear light), read on the queue.
    private var sum = [0.0, 0.0, 0.0]
    private var frames = 0

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: begin()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { ok ? self.begin() : (self.denied = true) }
            }
        default: denied = true
        }
    }

    func stop() {
        queue.async {
            self.hold(false)
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func begin() {
        queue.async {
            if !self.configured { self.configure() }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    private func configure() {
        configured = true
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
            camera = device
        }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
    }

    // Holds (or frees) the camera's exposure and white balance, so every colour is measured the same way.
    private func hold(_ on: Bool) {
        guard let camera, (try? camera.lockForConfiguration()) != nil else { return }
        if on {
            if camera.isExposureModeSupported(.locked) { camera.exposureMode = .locked }
            if camera.isWhiteBalanceModeSupported(.locked) { camera.whiteBalanceMode = .locked }
        } else {
            if camera.isExposureModeSupported(.continuousAutoExposure) { camera.exposureMode = .continuousAutoExposure }
            if camera.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { camera.whiteBalanceMode = .continuousAutoWhiteBalance }
        }
        camera.unlockForConfiguration()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        // The middle half of the picture, every 8th pixel.
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        for y in stride(from: height / 4, to: height * 3 / 4, by: 8) {
            for x in stride(from: width / 4, to: width * 3 / 4, by: 8) {
                let p = base + y * row + x * 4
                b += Self.linear[Int(p[0])]; g += Self.linear[Int(p[1])]; r += Self.linear[Int(p[2])]
                n += 1
            }
        }
        guard n > 0 else { return }
        sum[0] += r / n; sum[1] += g / n; sum[2] += b / n
        frames += 1
    }

    // The average colour over the next half second.
    private func measure() async -> [Double] {
        await withCheckedContinuation { done in
            queue.async {
                self.sum = [0, 0, 0]; self.frames = 0
                self.queue.asyncAfter(deadline: .now() + 0.5) {
                    let n = Double(max(1, self.frames))
                    done.resume(returning: self.sum.map { $0 / n })
                }
            }
        }
    }

    private func onQueue(_ work: @escaping () -> Void) async {
        await withCheckedContinuation { done in queue.async { work(); done.resume() } }
    }

    @MainActor
    func run(_ light: Light, bus: LightBus) async {
        guard session.isRunning else {
            phase = .failed("The camera isn't running. Allow camera access in Settings.")
            return
        }
        // WiZ fades about 0.3 s between colours; Yeelight takes about one command a second.
        let settle: UInt64 = light.kind == .yeelight ? 1_300_000_000 : 900_000_000
        phase = .measuring("White")
        await onQueue { self.hold(false) }
        bus.probe(light, .white)
        try? await Task.sleep(nanoseconds: 1_800_000_000)       // the camera settles on the white
        await onQueue { self.hold(true) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        let white = await measure()

        var seen: [[Double]] = []
        for (probe, name) in [(LightBus.Probe.off, "Off"), (.red, "Red"), (.green, "Green"), (.blue, "Blue")] {
            phase = .measuring(name)
            bus.probe(light, probe)
            try? await Task.sleep(nanoseconds: settle)
            seen.append(await measure())
        }
        await onQueue { self.hold(false) }
        bus.probe(light, .white)

        let room = seen[0]
        let columns = seen.dropFirst().map { c in (0..<3).map { max(0, c[$0] - room[$0]) } }
        // Each colour has to show up clearly above the room, and white must not be burnt out.
        let weakest = columns.map { $0.max() ?? 0 }.min() ?? 0
        if white.max() ?? 0 > 0.97 {
            phase = .failed("Too bright for the camera. Point it at a wall a little further from the light, not at the bulb.")
            return
        }
        if weakest < 0.01 {
            phase = .failed("The camera couldn't see the light change. Point it at the wall or ceiling this light shines on, with other lights dimmed.")
            return
        }
        // M: camera colour = M × LED levels. Columns are what red, green and blue LEDs each looked like.
        let m = [columns[0][0], columns[1][0], columns[2][0],
                 columns[0][1], columns[1][1], columns[2][1],
                 columns[0][2], columns[1][2], columns[2][2]]
        guard let fix = Self.inverse(m) else {
            phase = .failed("The colours looked too alike to tell apart. Try another spot, with other lights dimmed.")
            return
        }
        bus.setColourFix(light, fix)
        phase = .done
    }

    // Shows a few colours in turn on the light, through the new calibration.
    @MainActor
    func test(_ light: Light, bus: LightBus) async {
        let hues: [(String, Double, Double, Double)] = [
            ("Red", 1, 0, 0), ("Orange", 1, 0.25, 0), ("Yellow", 1, 0.85, 0), ("Green", 0, 1, 0),
            ("Cyan", 0, 0.9, 1), ("Blue", 0, 0, 1), ("Purple", 0.55, 0, 1), ("Pink", 1, 0.05, 0.35),
        ]
        for (name, r, g, b) in hues {
            phase = .measuring(name)
            bus.show(light, r: r, g: g, b: b)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
        }
        phase = .done
    }

    static func inverse(_ m: [Double]) -> [Double]? {
        let a = m[0], b = m[1], c = m[2], d = m[3], e = m[4], f = m[5], g = m[6], h = m[7], i = m[8]
        let det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
        let scale = max(abs(a), abs(e), abs(i))
        guard abs(det) > 1e-6 * scale * scale * scale else { return nil }
        return [(e * i - f * h) / det, (c * h - b * i) / det, (b * f - c * e) / det,
                (f * g - d * i) / det, (a * i - c * g) / det, (c * d - a * f) / det,
                (d * h - e * g) / det, (b * g - a * h) / det, (a * e - b * d) / det]
    }

    private static let linear: [Double] = (0..<256).map { i in
        let c = Double(i) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
}

// "Calibrate colours" for one light: the camera, what to do, Start, then Test.
@MainActor
struct CalibrateView: View {
    let light: Light
    @ObservedObject var bus: LightBus
    @StateObject private var calibrator = LightCalibrator()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var busy = false

    var body: some View {
        ZStack {
            DotPage()
            VStack(spacing: 18) {
                HStack {
                    SoftCircle(symbol: "xmark", size: 46) { dismiss() }
                    Spacer()
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Calibrate colours").font(.system(size: 24)).foregroundStyle(Theme.softText(scheme))
                    Text(light.name).font(.system(size: 15)).foregroundStyle(Theme.softGrey(scheme))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                CameraPreview(session: calibrator.session)
                    .frame(height: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(.white.opacity(0.6), lineWidth: 1))
                    .shadow(color: .black.opacity(0.08), radius: 14, y: 8)

                Text(status)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.softText(scheme))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .soft(26)

                Spacer(minLength: 0)

                HStack(spacing: 12) {
                    if calibrator.phase == .done {
                        pill("Test colours", dark: false) {
                            busy = true
                            Task { await calibrator.test(light, bus: bus); busy = false }
                        }
                    }
                    pill(calibrator.phase == .ready ? "Start" : "Calibrate again", dark: true) {
                        busy = true
                        Task { await calibrator.run(light, bus: bus); busy = false }
                    }
                }
                .disabled(busy)
                .opacity(busy ? 0.5 : 1)

                if bus.lights.first(where: { $0.id == light.id })?.colourFix != nil {
                    Button("Reset to typical colours") { bus.setColourFix(light, nil) }
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.softGrey(scheme))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .onAppear { calibrator.start() }
        .onDisappear { calibrator.stop() }
    }

    private var status: String {
        if calibrator.denied { return "Camera access is off. Turn it on in Settings → TV Remote → Camera." }
        switch calibrator.phase {
        case .ready:
            return "Dim the other lights. Point the camera at the wall or ceiling this light shines on (not at the bulb) "
                + "and keep the iPhone still. The light will go white, off, red, green and blue, for about 6 seconds."
        case .measuring(let name):
            return busy ? "Showing \(name)… keep still." : name
        case .done:
            return "Done. This light's colours are now corrected, for Sync with TV and for colours you pick. Tap Test colours to check."
        case .failed(let why):
            return why
        }
    }

    private func pill(_ title: String, dark: Bool, action: @escaping () -> Void) -> some View {
        Button {
            haptic(.medium)
            action()
        } label: {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(dark ? .white : Theme.softText(scheme))
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .background(Capsule().fill(dark ? Color(hex: 0x2A2A2C) : Theme.softFill(scheme)))
                .shadow(color: .black.opacity(0.08), radius: 10, y: 5)
        }
        .buttonStyle(Pressable())
    }
}
