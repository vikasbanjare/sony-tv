import SwiftUI

// What a moment does: the TV (on/off, an app, an input, a picture mode) and the lights.
struct MomentEditor: View {
    let id: MomentID
    @ObservedObject var bus: LightBus
    @Environment(\.dismiss) private var dismiss
    @State private var moment: Moment = Moment.defaults(.movie)
    @State private var loaded = false

    private var apps: [TVApp] { Bravia.savedApps() ?? TVApp.defaults }
    private var modes: [String] {
        let saved = UserDefaults.standard.stringArray(forKey: "pictureModes") ?? []
        return saved.isEmpty ? ["standard", "cinema", "game", "vivid"] : saved
    }

    // Every lights choice, as (code, name).
    private var lightChoices: [(String, String)] {
        var list: [(String, String)] = [("leave", "Leave as they are"), ("off", "Turn off"),
                                        ("white:2200", "Candle white"), ("white:2700", "Warm white"),
                                        ("white:5000", "Daylight"), ("colour:225", "Blue"), ("colour:275", "Purple"),
                                        ("colour:125", "Green")]
        list += bus.saved.map { ("saved:" + $0.name, $0.name + " (saved)") }
        list += WizScene.all.map { ("scene:\($0.id)", $0.name) }
        return list
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("TV") {
                    Picker("TV", selection: $moment.tv) {
                        Text("Leave as it is").tag(Moment.TVPlan.leave)
                        Text("Turn on").tag(Moment.TVPlan.on)
                        Text("Turn off").tag(Moment.TVPlan.off)
                    }
                    if moment.tv == .on {
                        Picker("Open", selection: Binding(
                            get: { moment.appPackage ?? "" },
                            set: { package in
                                moment.appPackage = package.isEmpty ? nil : package
                                moment.appTitle = apps.first { $0.package == package }?.title
                            })) {
                            Text("Nothing").tag("")
                            ForEach(apps) { app in Text(app.title).tag(app.package) }
                        }
                        Picker("Input", selection: Binding(get: { moment.input ?? 0 },
                                                           set: { moment.input = $0 == 0 ? nil : $0 })) {
                            Text("Keep").tag(0)
                            ForEach(1...4, id: \.self) { Text("HDMI \($0)").tag($0) }
                        }
                        Picker("Picture", selection: Binding(get: { moment.pictureMode ?? "" },
                                                             set: { moment.pictureMode = $0.isEmpty ? nil : $0 })) {
                            Text("Keep").tag("")
                            ForEach(modes, id: \.self) { Text($0.prefix(1).uppercased() + $0.dropFirst()).tag($0) }
                        }
                    }
                }
                Section {
                    Picker("Lights", selection: $moment.lights) {
                        ForEach(lightChoices, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    if moment.lights != "off", moment.lights != "leave", !moment.lights.hasPrefix("saved:") {
                        HStack {
                            Text("Brightness")
                            Slider(value: Binding(get: { Double(moment.level) }, set: { moment.level = Int($0) }),
                                   in: 5...100, step: 5)
                            Text("\(moment.level)%").monospacedDigit().frame(width: 44, alignment: .trailing)
                        }
                    }
                } header: {
                    Text("Lights")
                } footer: {
                    Text("Picture modes need the TV's pre-shared key (set it in Remote settings). Say \"\(id.title) with "
                         + "TV Remote\" to Siri, or add it in the Shortcuts app.")
                }
                Section {
                    Button("Reset to the original") { moment = Moment.defaults(id) }
                }
            }
            .navigationTitle(id.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { moment.save(id); dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            moment = Moment.load(id)
        }
    }
}
