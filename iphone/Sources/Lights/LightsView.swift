import SwiftUI
import UIKit

// Your lights: a large title with how many are on, "Follow the TV" on glass, scenes, a 2×2 grid of
// lamp tiles (a glowing colour with the brightness in dots when on, a plain slab when off; tap to switch,
// hold for more), then Brightness on a dotted slider, and Colour.
@MainActor
struct LightsView: View {
    // false when it is a tab: no back button.
    var showsBack = true
    // false while another tab is showing: questions wait until the Lights tab is open.
    var active = true
    @StateObject private var bus = LightBus()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var brightness = 80        // percent, 10-100
    @State private var hue = 28.0             // degrees
    @State private var white: Int?            // a white (kelvin) instead of a colour
    @State private var scene: String?
    @State private var syncing = false
    @State private var showColour = false
    @State private var showHelp = false
    @State private var settleSend: Task<Void, Never>?
    @State private var calibrating: Light?
    @State private var controlling: LampRef?
    @State private var naming: PlaceNaming?
    @State private var placeName = ""
    @State private var lampName = ""
    @State private var savingScene = false
    @State private var sceneName = ""
    @State private var allBulbScenes = false
    @State private var speed = 100
    @State private var editingMoment: MomentID?
    @State private var runningMoment: MomentID?
    @State private var showNetwork = false
    @Environment(\.scenePhase) private var phase

    private enum PlaceNaming: Identifiable { case new, rename; var id: Self { self } }

    var body: some View {
        ZStack {
            DotPage()
            ScrollView {
                VStack(spacing: 14) {
                    topRow
                    if !bus.lights.isEmpty { moments }
                    SpotifyStrip()
                    if !bus.rooms.isEmpty { roomRow }
                    if !bus.lights.isEmpty { brightnessRow }
                    if !bus.lights.isEmpty { scenes }
                    grid
                    if !bus.lights.isEmpty {
                        colourRow
                        bulbScenes
                    }
                    syncPill
                    if let message = bus.message {
                        Caption(message).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if showHelp || bus.lights.isEmpty {
                        Text("Philips WiZ: in the WiZ app, Settings → Security → turn on \"Allow local communication\". "
                             + "Yeelight lamps: in the Yeelight app, open the lamp → Settings → turn on \"LAN Control\". "
                             + "Lights only work on the same Wi-Fi as this iPhone.")
                            .font(.system(size: 12))
                            .foregroundStyle(Look.mute(scheme))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .onChange(of: brightness) { _, _ in sendPick() }
        .onChange(of: hue) { _, _ in colourTouched = true; sendPick() }
        .onChange(of: white) { _, _ in colourTouched = true; sendPick() }
        // Each time the app opens: if this is another Wi-Fi (a friend's place), its lights show up by themselves.
        .task {
            if UserDefaults.standard.bool(forKey: "openNetwork") { showNetwork = true }   // for screenshots
            await bus.scan()
        }
        .onChange(of: phase) { _, now in if now == .active { Task { await bus.scan() } } }
        .alert(naming == .rename ? "Rename this place" : "New place", isPresented: Binding(
            get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("e.g. Rahul's flat", text: $placeName)
            Button("Cancel", role: .cancel) { naming = nil }
            Button(naming == .rename ? "Rename" : "Add") {
                if naming == .rename { bus.renamePlace(placeName) } else {
                    bus.addPlace(placeName)
                    Task { await bus.scan() }
                }
                naming = nil
            }
        } message: {
            Text(naming == .rename ? "" : "Join that place's Wi-Fi first. Its lights are kept apart from yours.")
        }
        .onChange(of: active ? bus.toName.first?.id : nil, initial: true) { _, id in
            if id != nil, let lamp = bus.toName.first { bus.blink(lamp) }
        }
        .alert("Save this scene", isPresented: $savingScene) {
            TextField("e.g. Reading", text: $sceneName)
            Button("Cancel", role: .cancel) { sceneName = "" }
            Button("Save") { bus.saveScene(sceneName); scene = sceneName.trimmingCharacters(in: .whitespaces); sceneName = "" }
        } message: {
            Text(bus.room.map { "Saves how the \($0) lamps are set now." } ?? "Saves how every lamp is set now.")
        }
        .sheet(item: $editingMoment) { id in MomentEditor(id: id, bus: bus).presentationDetents([.large]) }
        .alert("Which lamp is blinking?", isPresented: Binding(
            get: { active && naming == nil && bus.toName.first != nil }, set: { _ in })) {
            TextField("e.g. Sofa lamp", text: $lampName)
            Button("Skip", role: .cancel) { bus.nameNext(nil); lampName = "" }
            Button("Save") {
                let name = lampName.trimmingCharacters(in: .whitespaces)
                bus.nameNext(name.isEmpty ? nil : name)
                lampName = ""
            }
        } message: {
            Text("\(bus.toName.first?.name ?? "A lamp") is blinking now. Give it a name you'll recognise.")
        }
        .sheet(isPresented: $showNetwork) { NetworkView(bus: bus).presentationDragIndicator(.visible) }
        .fullScreenCover(isPresented: $syncing) { SyncView(bus: bus) }
        .sheet(item: $calibrating) { light in CalibrateView(light: light, bus: bus) }
        .sheet(item: $controlling) { ref in
            LampView(lightID: ref.id, bus: bus) { light in
                Task { try? await Task.sleep(nanoseconds: 500_000_000); calibrating = light }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: Pieces

    // The bulb scene showing in the room picked, if any.
    private var activeScene: Int? { bus.inScope.first { $0.on && $0.sceneId != nil }?.sceneId }
    @State private var colourTouched = false

    // Movie night, Gaming, Bedtime: the TV and the lights in one tap. Hold one to change what it does.
    private var moments: some View {
        HStack(spacing: 10) {
            ForEach(MomentID.allCases) { id in
                let moment = Moment.load(id)
                Button {
                    haptic(.medium)
                    runningMoment = id
                    scene = nil
                    Task { await MomentRunner.run(id, bus: bus); runningMoment = nil }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: id.symbol).font(.system(size: 17))
                            Spacer()
                            if runningMoment == id { ProgressView().controlSize(.mini) }
                        }
                        Text(id.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                        Text(moment.summary).font(.system(size: 11)).foregroundStyle(Look.mute(scheme)).lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .foregroundStyle(Look.ink(scheme))
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                    .glass(22)
                }
                .buttonStyle(Pressable())
                .contextMenu {
                    Button("Edit \(id.title)…", systemImage: "slider.horizontal.3") { editingMoment = id }
                }
                .accessibilityHint("Sets the TV and the lights. Touch and hold to edit.")
            }
        }
    }

    // All lamps, or one room's.
    private var roomRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach([nil] + bus.rooms.map(Optional.some), id: \.self) { room in
                    let on = bus.room == room
                    Button {
                        haptic()
                        bus.room = room
                        scene = nil
                    } label: {
                        Text(room ?? "All rooms")
                            .font(.system(size: 13, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Look.page(scheme) : Look.ink(scheme))
                            .padding(.horizontal, 14)
                            .frame(height: 32)
                            .background(Capsule().fill(on ? Look.ink(scheme) : Look.ink(scheme).opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    // The scenes built into the bulbs, as colour swatches, with a speed for the moving ones.
    private var bulbScenes: some View {
        let shown = allBulbScenes ? WizScene.all : Array(WizScene.all.prefix(6))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Bulb scenes").foregroundStyle(Look.ink(scheme))
                Spacer()
                Button(allBulbScenes ? "Fewer" : "All \(WizScene.all.count)") {
                    withAnimation(.snappy) { allBulbScenes.toggle() }
                }
                .foregroundStyle(Look.mute(scheme))
            }
            .font(.system(size: 15))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(shown) { item in
                    let on = activeScene == item.id
                    Button {
                        haptic(.medium)
                        scene = nil
                        colourTouched = false
                        bus.setScene(item, speed: speed, level: brightness)
                    } label: {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(LinearGradient(colors: item.colours.map { Color(hex: $0) },
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(height: 58)
                            .overlay(alignment: .bottomLeading) {
                                Text(item.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .shadow(color: .black.opacity(0.35), radius: 3)
                                    .padding(8)
                            }
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Look.ink(scheme), lineWidth: on ? 2 : 0))
                    }
                    .buttonStyle(Pressable())
                    .accessibilityLabel(item.name)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack(spacing: 8) {
                ForEach(WizScene.routines) { item in
                    let on = activeScene == item.id
                    Button {
                        haptic(.medium)
                        scene = nil
                        colourTouched = false
                        bus.setScene(item, level: item.id == WizScene.bedtime.id ? max(brightness, 40) : 100)
                    } label: {
                        Label(item.name, systemImage: item.id == WizScene.bedtime.id ? "moon" : "sunrise")
                            .font(.system(size: 13, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Look.page(scheme) : Look.ink(scheme))
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(Capsule().fill(on ? Look.ink(scheme) : Look.ink(scheme).opacity(0.07)))
                    }
                    .buttonStyle(Pressable())
                }
            }
            Text("Both take about 30 minutes and run in the bulbs, so the phone can sleep. To start them at a set time: Shortcuts app → Automation → Time of Day → Bedtime Fade or Wake-Up Glow.")
                .font(.system(size: 11))
                .foregroundStyle(Look.mute(scheme))
            if activeScene != nil, !WizScene.routines.contains(where: { $0.id == activeScene }) {
                VStack(spacing: 4) {
                    HStack {
                        Text("Speed").foregroundStyle(Look.ink(scheme))
                        Spacer()
                        Text(speed < 70 ? "Slow" : speed > 140 ? "Fast" : "Medium").foregroundStyle(Look.mute(scheme))
                    }
                    .font(.system(size: 14))
                    DotMeter(value: $speed, range: 10...200, dot: 3.2, gap: 5, color: Look.ink(scheme)) {}
                        .frame(height: 30)
                        .onChange(of: speed) { _, now in bus.setSpeed(now) }
                }
            }
        }
        .padding(18)
        .soft(28)
    }

    private var onCount: Int { bus.lights.filter(\.on).count }

    // "Lights / 3 of 4 on"; scan again and how to add lights on the right.
    private var topRow: some View {
        HStack(alignment: .center, spacing: 10) {
            if showsBack {
                SoftCircle(symbol: "chevron.left", size: 48) { dismiss() }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Lights")
                    .font(.system(size: 36, weight: .light))
                    .tracking(-1.1)
                    .foregroundStyle(Look.ink(scheme))
                placeMenu
            }
            Spacer()
            SoftCircle(symbol: "wifi", size: 48) { showNetwork = true }
                .disabled(bus.scanning)
                .opacity(bus.scanning ? 0.5 : 1)
                .accessibilityLabel("Look for lights again")
            SoftCircle(symbol: "plus", size: 48) { withAnimation(.snappy) { showHelp.toggle() } }
                .accessibilityLabel("How to add lights")
        }
        .frame(minHeight: 70)
    }

    // "Home · 3 of 4 on ⌄": pick another place (a friend's), add one, rename or remove it.
    private var placeMenu: some View {
        Menu {
            Picker("Place", selection: Binding(get: { bus.place }, set: { bus.pick($0) })) {
                ForEach(bus.places, id: \.self) { Text($0).tag($0) }
            }
            Divider()
            Button { placeName = ""; naming = .new } label: { Label("New place…", systemImage: "plus") }
            Button { placeName = bus.place; naming = .rename } label: { Label("Rename \(bus.place)", systemImage: "pencil") }
            if bus.places.count > 1 {
                Button(role: .destructive) { bus.removePlace() } label: {
                    Label("Remove \(bus.place)", systemImage: "trash")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(bus.place).foregroundStyle(Look.ink(scheme))
                Text("·")
                Text(bus.lights.isEmpty ? (bus.scanning ? "Looking on this Wi-Fi…" : "None found yet")
                                        : "\(onCount) of \(bus.lights.count) on")
                    .contentTransition(.numericText())
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
            }
            .font(.system(size: 14))
            .foregroundStyle(Look.mute(scheme))
        }
        .accessibilityLabel("Place: \(bus.place). Change place")
    }

    // A glass pill: the lights follow the colours on the TV.
    private var syncPill: some View {
        Button {
            haptic(.medium)
            syncing = true
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "tv").font(.system(size: 20, weight: .light))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Follow the TV").font(.system(size: 19)).tracking(-0.3)
                    Text("Lamps copy the colours on screen").font(.system(size: 13)).foregroundStyle(Look.mute(scheme))
                }
                Spacer(minLength: 4)
                Text("Start")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 38)
                    .background(Capsule().fill(Look.green(scheme)))
            }
            .foregroundStyle(Look.ink(scheme))
            .padding(.leading, 22)
            .padding(.trailing, 14)
            .frame(height: 78)
            .glass(39)
            .opacity(bus.lights.isEmpty ? 0.5 : 1)
        }
        .buttonStyle(Pressable())
        .disabled(bus.lights.isEmpty)
    }

    // All off, Movie, Evening, Bright: one tap sets every lamp.
    private var scenes: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(["All off", "Movie", "Evening", "Bright"] + bus.saved.map(\.name), id: \.self) { name in
                    let on = scene == name
                    Button {
                        haptic(.medium)
                        apply(name)
                    } label: {
                        Text(name)
                            .font(.system(size: 14))
                            .foregroundStyle(on ? Look.page(scheme) : Look.ink(scheme))
                            .padding(.horizontal, 18)
                            .frame(height: 40)
                            .background { if on { Capsule().fill(Look.ink(scheme)) } }
                            .glass(20)
                    }
                    .buttonStyle(Pressable())
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .contextMenu {
                        if bus.saved.contains(where: { $0.name == name }) {
                            Button("Delete \(name)", systemImage: "trash", role: .destructive) { bus.deleteScene(name) }
                        }
                    }
                }
                Button {
                    haptic()
                    savingScene = true
                } label: {
                    Label("Save", systemImage: "plus")
                        .font(.system(size: 14))
                        .foregroundStyle(Look.ink(scheme))
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .glass(20)
                }
                .buttonStyle(Pressable())
                .accessibilityLabel("Save the lamps as a scene")
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .padding(.horizontal, -20)
    }

    private func apply(_ name: String) {
        scene = name
        colourTouched = true
        if let saved = bus.saved.first(where: { $0.name == name }) { bus.applySaved(saved); return }
        switch name {
        case "All off":
            bus.setAllPower(false)
        case "Movie":
            bus.setAllPower(true); white = 2700; brightness = 30
        case "Evening":
            bus.setAllPower(true); white = 2700; brightness = 55
        default:
            bus.setAllPower(true); white = 5000; brightness = 100
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(Array(bus.lights.enumerated()), id: \.element.id) { index, light in
                tile(light, colours: tileColours(light) ?? Look.lamps[index % Look.lamps.count])
            }
        }
    }

    // On: a glowing colour tile, the brightness in dots and a small meter. Off: a plain slab.
    private func tile(_ light: Light, colours: [Color]) -> some View {
        Button {
            haptic(.medium)
            scene = nil
            bus.setPower(light, !light.on)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Text(light.name)
                        .font(.system(size: 15))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(light.on ? Look.onTile(scheme) : Look.mute(scheme))
                    Spacer(minLength: 4)
                    Text(light.on ? "On" : "Off")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(light.on ? Look.chipInk(scheme) : Look.mute(scheme))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(light.on ? Look.chip(scheme) : Color.gray.opacity(0.16)))
                }
                Spacer(minLength: 10)
                DotDigits(text: light.on ? "\(light.level ?? brightness)" : "0", dot: 4.2, gap: 2.8,
                          color: light.on ? .white : Look.ink(scheme).opacity(0.25))
                Spacer(minLength: 10)
                if light.on {
                    DotBar(count: 15, lit: Int((Double(light.level ?? brightness) / 100 * 15).rounded()), dot: 2.6, gap: 3.6)
                } else {
                    Text("Tap to turn on").font(.system(size: 12)).foregroundStyle(Look.mute(scheme))
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 160, maxHeight: 160, alignment: .leading)
            .background {
                if light.on {
                    GlowTile(colors: colours, radius: 32)
                } else {
                    Color.clear.soft(32)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        }
        .buttonStyle(Pressable())
        // Its own controls: brightness, colour wheel, whites and more.
        .overlay(alignment: .bottomTrailing) {
            Button {
                haptic()
                controlling = LampRef(id: light.id)
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(light.on ? Look.chipInk(scheme) : Look.ink(scheme))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(light.on ? Look.chip(scheme) : Color.gray.opacity(0.16)))
            }
            .buttonStyle(Pressable())
            .padding(12)
            .accessibilityLabel("\(light.name) controls")
        }
        .accessibilityLabel("\(light.name), \(light.on ? "on, \(light.level ?? brightness)%" : "off")")
        .accessibilityHint(light.on ? "Turns it off" : "Turns it on")
        .contextMenu {
            Button { controlling = LampRef(id: light.id) } label: {
                Label("Brightness and colour…", systemImage: "slider.horizontal.3")
            }
            Picker("During Follow the TV", selection: Binding(
                get: { light.follows?.rawValue ?? "auto" },
                set: { bus.setFollow(light, Follow(rawValue: $0)) })) {
                Text("Automatic (\(bus.follow(of: light).title))").tag("auto")
                ForEach(Follow.allCases) { follow in Text(follow.title).tag(follow.rawValue) }
            }
            Button { bus.blink(light) } label: { Label("Blink", systemImage: "light.beacon.max") }
            Button { calibrating = light } label: {
                Label(light.colourFix == nil ? "Calibrate colours" : "Calibrate colours (done)", systemImage: "camera.aperture")
            }
            Button(role: .destructive) { bus.forget(light) } label: { Label("Forget", systemImage: "trash") }
        }
    }

    // A lamp set by hand glows in its own colour.
    private func tileColours(_ light: Light) -> [Color]? {
        if let id = light.sceneId, let scene = WizScene.find(id) {
            let a = Color(hex: scene.colours[0]), b = Color(hex: scene.colours[1])
            return [b, a, a.opacity(0.75), b.opacity(0.4)]
        }
        if let h = light.hue, let sat = light.saturation {
            return [Color(hue: h / 360, saturation: min(1, sat * 1.05), brightness: 0.72),
                    Color(hue: h / 360, saturation: sat * 0.9, brightness: 0.88),
                    Color(hue: h / 360, saturation: sat * 0.55, brightness: 0.96),
                    Color(hue: h / 360, saturation: sat * 0.25, brightness: 1)]
        }
        if let k = light.kelvin {
            let c = WhiteBar.colour(k)
            return [c.opacity(1), c.opacity(0.85), c.opacity(0.6), c.opacity(0.35)]
        }
        return nil
    }

    // "Brightness · all lamps that are on 80%" over a dotted slider.
    private var brightnessRow: some View {
        VStack(spacing: 4) {
            // Master: every light in the room picked (or the whole place) on or off, and their brightness.
            let scoped = bus.inScope
            let lit = scoped.filter(\.on).count
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(bus.room ?? "All lights").font(.system(size: 17, weight: .medium)).foregroundStyle(Look.ink(scheme))
                    Text("\(lit) of \(scoped.count) on · \(brightness)%")
                        .font(.system(size: 13)).foregroundStyle(Look.mute(scheme)).monospacedDigit()
                        .contentTransition(.numericText())
                }
                Spacer()
                Toggle("", isOn: Binding(get: { lit > 0 }, set: { on in
                    haptic(.medium)
                    scene = nil
                    bus.setAllPower(on)
                }))
                .labelsHidden()
                .tint(Look.green(scheme))
                .accessibilityLabel(bus.room.map { "\($0) lights" } ?? "All lights")
            }
            DotMeter(value: $brightness, range: 10...100, dot: 3.2, gap: 5, color: Look.ink(scheme)) { scene = nil }
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .soft(30)
    }

    // "Colour / Warm white"; + opens the spectrum and the two whites.
    private var colourRow: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Colour").font(.system(size: 16)).foregroundStyle(Theme.softText(scheme))
                    Text(colourName).font(.system(size: 13)).foregroundStyle(Theme.softGrey(scheme))
                }
                Spacer()
                SoftCircle(symbol: showColour ? "minus" : "plus", size: 44) { withAnimation(.snappy) { showColour.toggle() } }
            }
            .padding(.leading, 22)
            .padding(.trailing, 12)
            .frame(height: 72)
            if showColour {
                VStack(spacing: 16) {
                    HueBar(hue: $hue, active: white == nil) { white = nil }
                        .padding(.horizontal, 4)
                    HStack(spacing: 8) {
                        Chip(title: "Warm white", swatch: Color(hex: 0xFFE2B8), selected: white == 2700) { white = 2700 }
                        Chip(title: "Daylight", swatch: Color(hex: 0xEEF3FF), selected: white == 5000) { white = 5000 }
                        Spacer()
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
        }
        .soft(36)
    }

    // MARK: Colour

    private var colourName: String {
        if let white { return white < 4000 ? "Warm white" : "Daylight" }
        switch hue {
        case ..<14, 345...: return "Red"
        case ..<40: return "Orange"
        case ..<65: return "Yellow"
        case ..<160: return "Green"
        case ..<200: return "Cyan"
        case ..<250: return "Blue"
        case ..<295: return "Purple"
        default: return "Pink"
        }
    }

    // Sends the colour now (at most 12 times a second while dragging), then once more when you stop,
    // so the last value always arrives.
    private func sendPick() {
        // Showing a bulb scene: brightness changes keep the scene.
        if let id = activeScene, let scene = WizScene.find(id), !colourTouched {
            settleSend?.cancel()
            settleSend = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
                bus.setScene(scene, speed: speed, level: brightness)
            }
            return
        }
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        if let white {
            if white < 4000 { r = 1; g = 0.78; b = 0.5 }
        } else {
            _ = UIColor(hue: hue / 360, saturation: 1, brightness: 1, alpha: 1).getRed(&r, green: &g, blue: &b, alpha: &a)
        }
        let level = Double(brightness) / 100
        let temp = white ?? 5000
        let plain = white != nil
        bus.setColor(r: Double(r), g: Double(g), b: Double(b), brightness: level, live: true, white: plain, temp: temp)
        settleSend?.cancel()
        settleSend = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            bus.setColor(r: Double(r), g: Double(g), b: Double(b), brightness: level, white: plain, temp: temp)
        }
    }
}

// A thin spectrum with a round handle in the colour it's on. Drag or tap anywhere along it.
@MainActor
struct HueBar: View {
    @Binding var hue: Double
    var active = true
    var touched: () -> Void = {}
    @State private var dragging = false

    private static let spectrum: [Color] = stride(from: 0.0, through: 360.0, by: 30.0).map {
        Color(hue: $0 / 360, saturation: 0.8, brightness: 1)
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: Self.spectrum, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 8)
                    .opacity(active ? 1 : 0.5)
                Circle()
                    .fill(Color(hue: hue / 360, saturation: 0.8, brightness: 1))
                    .frame(width: 26, height: 26)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                    .scaleEffect(dragging ? 1.15 : 1)
                    .opacity(active ? 1 : 0.6)
                    .offset(x: width * CGFloat(hue / 360) - 13)
            }
            .frame(height: 26)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !dragging {
                            dragging = true
                            haptic()
                            touched()
                        }
                        hue = Double(min(359, max(0, g.location.x / max(1, width) * 360)))
                    }
                    .onEnded { _ in dragging = false }
            )
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: dragging)
        }
        .frame(height: 30)
    }
}

// While the lights follow the TV, in the soft look: the camera in a 3:4 card with the TV's outline (tap
// the TV if it's wrong), a feathered tile per light in the colour it's showing now, what's on screen,
// and a soft bar with the colour strength and Stop.
@MainActor
struct SyncView: View {
    @ObservedObject var bus: LightBus
    @StateObject private var sampler = ColorSampler()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var strength = 60          // percent

    var body: some View {
        ZStack {
            DotPage()
            ScrollView {
                VStack(spacing: 14) {
                    header
                    HStack(alignment: .top, spacing: 14) {
                        camera.frame(width: 168, height: 224)
                        status
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(bus.lights.filter(\.on)) { light in lightCard(light) }
                    }
                    if !sampler.shares.isEmpty { ColourShares(shares: sampler.shares) }
                }
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom) { controls }
        }
        .onChange(of: strength) { _, value in sampler.intensity = Double(value) / 100 }
        .onChange(of: sampler.screen) { _, found in if found != nil { haptic(.medium) } }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            sampler.intensity = Double(strength) / 100
            sampler.onScene = { [weak bus] scene in bus?.apply(scene) }
            bus.startLive()
            sampler.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            sampler.onScene = nil
            sampler.stop()
            bus.stopLive()
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Caption("Sync with TV")
                Text(sampler.looking ? "Finding your TV" : (sampler.lost ? "Reading the middle" : "Following"))
                    .font(.system(size: 30))
                    .tracking(-1.2)
                    .foregroundStyle(Theme.softText(scheme))
                    .contentTransition(.opacity)
            }
            Spacer()
            SoftCircle(symbol: "xmark", size: 48) { dismiss() }
        }
        .animation(.easeOut(duration: 0.3), value: sampler.looking)
    }

    // The camera, the same 3:4 as its pictures so nothing is cropped, with the TV's outline.
    private var camera: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                if sampler.denied {
                    Text("Allow the camera in Settings → TV Remote")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .padding()
                } else {
                    CameraPreview(session: sampler.session)
                        .onTapGesture(coordinateSpace: .local) { location in
                            sampler.pick(at: CGPoint(x: location.x / size.width, y: location.y / size.height))
                        }
                    let outline = outlinePath(in: size)
                    Rectangle()
                        .fill(.black.opacity(sampler.screen == nil ? 0.2 : 0.5))
                        .reverseMask { outline.fill() }
                        .allowsHitTesting(false)
                    outline
                        .stroke(.white, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                        .shadow(color: .white.opacity(0.8), radius: 6)
                        .opacity(sampler.screen == nil ? 0 : 1)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Theme.rim, lineWidth: 1).opacity(0.5))
            .animation(.easeOut(duration: 0.4), value: sampler.screen)
        }
    }

    // What's happening: a tag, a line about it, and Find TV again.
    private var status: some View {
        VStack(alignment: .leading, spacing: 10) {
            Tag(text: sampler.looking ? "Looking" : (sampler.calibrated ? "Colour-matched" : "Estimated"),
                lit: !sampler.looking && sampler.calibrated)
            Text(tip)
                .font(.system(size: 14))
                .foregroundStyle(Theme.softText(scheme))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Toggle("Auto track", isOn: $sampler.autoTrack)
                .font(.system(size: 14))
                .foregroundStyle(Theme.softText(scheme))
                .tint(Theme.green)
            Chip(title: sampler.looking ? "Finding…" : "Find TV again") { sampler.findAgain() }
                .disabled(sampler.looking)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private var tip: String {
        if let hint = sampler.hint { return hint + "." }
        if sampler.looking { return "Your TV flashes for two seconds so the camera can match it. Keep the iPhone still." }
        if sampler.lost { return "Tap the TV in the picture." }
        let follow = sampler.autoTrack ? " Following it as the iPhone moves." : ""
        return (sampler.calibrated ? "Locked to your TV's screen and colours." : "Found the TV.") + follow + " Wrong place? Tap the TV."
    }

    // One light: a feathered tile in the colour it's showing, with its brightness.
    private func lightCard(_ light: Light) -> some View {
        let reading = sampler.scene[bus.follow(of: light)] ?? sampler.scene[.whole]
        let colour = reading.map { Color(red: $0.white ? 1 : $0.r, green: $0.white ? 0.82 : $0.g, blue: $0.white ? 0.6 : $0.b) }
            ?? Theme.softGrey(scheme)
        return VStack(alignment: .leading) {
            Text(String(Int(((reading?.brightness ?? 0) * 100).rounded())))
                .font(.system(size: 40, weight: .thin))
                .tracking(-1.5)
                .monospacedDigit()
            Spacer(minLength: 6)
            Text(light.name).font(.system(size: 14)).lineLimit(1)
            Text(bus.follow(of: light).title).font(.system(size: 11)).opacity(0.7)
        }
        .foregroundStyle(Color(hex: 0x23302A))
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 140, alignment: .leading)
        .background(Feather(centre: colour, edge: Color(hex: 0xF4F4F2), radius: 36))
        .animation(.easeOut(duration: 0.2), value: reading?.r)
    }

    // The bar: colour strength on a slider, and Stop.
    private var controls: some View {
        VStack(spacing: 12) {
            HStack {
                Caption("Colour strength")
                Spacer()
                Text("\(strength)%").font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.softText(scheme))
            }
            SoftSlider(value: $strength)
            Button {
                haptic(.medium)
                dismiss()
            } label: {
                Text("Stop")
                    .font(.system(size: 17))
                    .foregroundStyle(Look.page(scheme))
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(Capsule().fill(Theme.softText(scheme)))
            }
            .buttonStyle(Pressable())
        }
        .padding(16)
        .soft(32)
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    // The TV's outline in the camera card: its corners, 0-1 of the picture (the middle if not found).
    private func outlinePath(in size: CGSize) -> Path {
        let corners = sampler.screen ?? [CGPoint(x: 0.1, y: 0.3), CGPoint(x: 0.9, y: 0.3),
                                         CGPoint(x: 0.9, y: 0.6), CGPoint(x: 0.1, y: 0.6)]
        var path = Path()
        for (n, p) in corners.enumerated() {
            let point = CGPoint(x: p.x * size.width, y: p.y * size.height)
            if n == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

extension View {
    // Everything except where the mask is.
    func reverseMask<Mask: View>(@ViewBuilder _ mask: () -> Mask) -> some View {
        self.mask {
            Rectangle().overlay(alignment: .center) { mask().blendMode(.destinationOut) }.compositingGroup()
        }
    }
}

// How much of the screen each colour covers, as one bar with the names and percentages under it.
struct ColourShares: View {
    let shares: [Share]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let total = max(0.0001, shares.reduce(0) { $0 + $1.fraction })
        VStack(alignment: .leading, spacing: 10) {
            Caption("Colours on screen")
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(shares) { share in
                        Rectangle().fill(share.color).frame(width: max(2, geo.size.width * share.fraction / total - 2))
                    }
                }
                .clipShape(Capsule())
                .animation(.easeOut(duration: 0.2), value: shares)
            }
            .frame(height: 8)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(shares) { share in
                        HStack(spacing: 4) {
                            Circle().fill(share.color).frame(width: 8, height: 8)
                            Text("\(share.name) \(Int((share.fraction / total * 100).rounded()))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Theme.softText(scheme))
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(16)
        .soft(26)
    }
}

// Which lamp's controls are open (by id, so they follow the saved lamp).
struct LampRef: Identifiable { let id: String }
