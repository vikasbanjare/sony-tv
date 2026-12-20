import SwiftUI

// Where the TV is and its pre-shared key, with a Connect button that tests both.
@MainActor
struct SetupView: View {
    @EnvironmentObject private var tv: Bravia
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var key = ""
    @State private var testing = false
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("room") private var room = "Living room"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("192.168.1.50", text: $host)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Pre-shared key (optional)", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Room, e.g. Living room", text: $room)
                        .textInputAutocapitalization(.sentences)
                } header: {
                    Text("Your TV")
                } footer: {
                    Text("On the TV: Settings → Network & Internet → Home network → IP control → Simple IP control: On. "
                         + "That's all the buttons need. A pre-shared key, if your TV offers one there, adds your apps and "
                         + "typing. Turn on Remote start too, so the power button can switch the TV on.")
                }
                Section {
                    Picker("Appearance", selection: $appearance) {
                        Text("Automatic").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("Automatic follows your iPhone's Light or Dark setting.")
                }
                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            Text("Connect")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty || testing)
                    status
                }
            }
            .navigationTitle("TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                host = tv.host
                key = tv.psk
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch tv.state {
        case .on:
            Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .standby:
            Label("Connected. The TV is in standby.", systemImage: "moon.fill").foregroundStyle(.secondary)
        case .failed(let text):
            Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.secondary)
        case .connecting:
            Label("Connecting…", systemImage: "antenna.radiowaves.left.and.right")
        case .needsSetup:
            EmptyView()
        }
    }

    private func save() async {
        testing = true
        tv.host = host.trimmingCharacters(in: .whitespaces)
        tv.psk = key
        await tv.connect()
        testing = false
        if tv.state == .on || tv.state == .standby { dismiss() }
    }
}

// Types into the search box selected on the TV.
@MainActor
struct KeyboardView: View {
    @EnvironmentObject private var tv: Bravia
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 14) {
            Text("Type on your TV").font(.headline)
            HStack {
                TextField("Search…", text: $text)
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit { send() }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.15)))
                Button("Send") { send() }
                    .buttonStyle(.borderedProminent)
                    .disabled(text.isEmpty)
            }
            Text("Select a search box on the TV first.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .onAppear { focused = true }
    }

    private func send() {
        guard !text.isEmpty else { return }
        haptic()
        tv.type(text)
        dismiss()
    }
}
