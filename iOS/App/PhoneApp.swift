import SwiftUI
import WidgetKit

@main
struct PhoneApp: App {
    var body: some Scene { WindowGroup { SetupView() } }
}

struct SetupView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var url = PhoneSync.config?.url.absoluteString ?? ""
    @State private var readerKey = PhoneSync.config?.readerKey ?? ""
    @State private var current = PhoneSync.cached
    @State private var demoMode = PhoneSync.isDemo
    @State private var status: LocalizedStringKey?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        VStack(spacing: 8) {
                            ForEach(UsageSource.allCases, id: \.self) { source in
                                PhonePill(source: source, reading: current[source], date: context.date,
                                          height: 42, demo: demoMode)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Top: limit used. Bottom: days elapsed.")
                        if demoMode {
                            Text("Demo data")
                        } else if let last = current.items.map(\.observedAt).max() {
                            Text("Last reading: \(last, style: .relative) ago")
                        } else {
                            Text("No reading yet")
                        }
                    }
                }
                Section("Connect to your Mac") {
                    TextField("Server URL", text: $url, prompt: Text("http://mac.local:8766"))
                        .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                    SecureField("Reader key", text: $readerKey)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("Save and refresh") {
                        do {
                            try PhoneSync.configure(url: url, readerKey: readerKey)
                            demoMode = false
                            Task { await refresh() }
                        } catch {
                            status = "Check the server URL and reader key"
                        }
                    }
                    .disabled(busy)
                    if !busy, let status { Text(status).foregroundStyle(.secondary) }
                    Button(demoMode ? "Exit demo" : "Try demo without a Mac") {
                        demoMode.toggle()
                        PhoneSync.setDemo(demoMode)
                        current = PhoneSync.cached
                        status = nil
                        WidgetCenter.shared.reloadTimelines(ofKind: "CodexRemaining")
                        if !demoMode && PhoneSync.config != nil { Task { await refresh() } }
                    }
                    .disabled(busy)
                }
                Section {
                    Text("Add the AIPacebar rectangle below the clock on your Lock Screen.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("AIPacebar")
            .task { if PhoneSync.isDemo || PhoneSync.config != nil { await refresh() } }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, PhoneSync.config != nil { Task { await refresh() } }
            }
            .refreshable { await refresh() }
        }
    }

    @MainActor
    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            current = try await PhoneSync.latest()
            status = nil
            await PhoneSync.registerIfNeeded()
            WidgetCenter.shared.reloadTimelines(ofKind: "CodexRemaining")
        } catch PhoneSync.Failure.unauthorized {
            status = "Reader key was rejected"
        } catch {
            current = PhoneSync.cached
            status = "Could not reach the AIPacebar service"
        }
    }
}
