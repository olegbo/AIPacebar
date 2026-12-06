import SwiftUI
import WidgetKit

@main
struct PhoneApp: App {
    var body: some Scene { WindowGroup { SetupView() } }
}

struct SetupView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var readerKey = PhoneSync.previousReaderKey
    @State private var current = PhoneSync.cached
    @State private var selectedProviders = Set(PhoneSync.visibleProviders)
    @State private var demoMode = PhoneSync.isDemo
    @State private var status: LocalizedStringKey?
    @State private var busy = false
    @State private var saving = false

    private var visibleProviders: [UsageSource] {
        UsageSource.allCases.filter(selectedProviders.contains)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        VStack(spacing: 8) {
                            if visibleProviders.isEmpty {
                                Text("No providers selected").foregroundStyle(.secondary)
                            }
                            ForEach(visibleProviders, id: \.self) { source in
                                PhonePill(source: source, reading: current[source], date: context.date,
                                          display: current.display?.settings, height: 42, demo: demoMode)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(current.display == nil
                             ? "Top: limit used. Bottom: days elapsed."
                             : "Top: limit used. Bottom: work time elapsed.")
                        if demoMode {
                            Text("Demo data")
                        } else if let last = visibleProviders.compactMap({ current[$0]?.observedAt }).max() {
                            Text("Last reading: \(last, style: .relative) ago")
                        } else if !visibleProviders.isEmpty {
                            Text("No reading yet")
                        }
                    }
                }
                Section {
                    ForEach(UsageSource.allCases, id: \.self) { source in
                        Toggle(source.title, isOn: providerBinding(source))
                    }
                } header: {
                    Text("Show on iPhone")
                } footer: {
                    Text("This also controls your iPhone widgets. It does not change your Mac.")
                }
                Section {
                    SecureField("Reader key", text: $readerKey)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .submitLabel(.done)
                        .onSubmit { Task { await saveKey() } }
                    Button("Save and refresh") { Task { await saveKey() } }
                        .disabled(saving || busy || readerKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let status { Text(status).foregroundStyle(.secondary) }
                } header: {
                    Text("Access")
                } footer: {
                    if PhoneSync.config != nil { Text("Key saved") }
                }
                Section {
                    Button(demoMode ? "Exit demo" : "Try demo") {
                        demoMode.toggle()
                        PhoneSync.setDemo(demoMode)
                        current = PhoneSync.cached
                        status = nil
                        WidgetCenter.shared.reloadTimelines(ofKind: "CodexRemaining")
                        if !demoMode && PhoneSync.config != nil { Task { await refresh() } }
                    }
                    .disabled(busy || saving)
                    Text("Add the AIPacebar rectangle below the clock on your Lock Screen.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("AIPacebar")
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    if !saving, !PhoneSync.isDemo, PhoneSync.config != nil { await refresh(reloadWidget: false) }
                    do { try await Task.sleep(for: .seconds(60)) }
                    catch { return }
                }
            }
            .refreshable { await refresh() }
        }
    }

    private func providerBinding(_ source: UsageSource) -> Binding<Bool> {
        Binding(get: { selectedProviders.contains(source) }, set: { enabled in
            if enabled { selectedProviders.insert(source) }
            else { selectedProviders.remove(source) }
            PhoneSync.saveVisibleProviders(selectedProviders)
            WidgetCenter.shared.reloadTimelines(ofKind: "CodexRemaining")
        })
    }

    @MainActor
    private func saveKey() async {
        guard !saving, !busy, !readerKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        saving = true
        defer { saving = false }
        do {
            try await PhoneSync.connect(readerKey)
            readerKey = ""
            demoMode = false
            current = PhoneSync.cached
            status = nil
            WidgetCenter.shared.reloadTimelines(ofKind: "CodexRemaining")
            await refresh()
        } catch PhoneSync.Failure.unauthorized {
            status = "Reader key was rejected"
        } catch PhoneSync.Failure.settings {
            status = "Check the reader key"
        } catch {
            status = "Could not connect. Check your internet connection and try again."
        }
    }

    private func refresh(reloadWidget: Bool = true) async {
        guard !busy, PhoneSync.config != nil || PhoneSync.isDemo else { return }
        busy = true
        defer { busy = false }
        do {
            let incoming = try await PhoneSync.latest()
            let changed = incoming.hasDisplayChanges(from: current)
            current = incoming
            status = nil
            await PhoneSync.registerIfNeeded()
            if reloadWidget || changed { WidgetCenter.shared.reloadTimelines(ofKind: "CodexRemaining") }
        } catch PhoneSync.Failure.unauthorized {
            let cleared = PhoneSync.cached
            let changed = cleared.hasDisplayChanges(from: current)
            current = cleared
            status = "Reader key was rejected"
            if reloadWidget || changed { WidgetCenter.shared.reloadTimelines(ofKind: "CodexRemaining") }
        } catch {
            current = PhoneSync.cached
            status = "Could not reach the AIPacebar service"
        }
    }
}
