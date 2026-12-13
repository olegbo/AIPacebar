import SwiftUI
import WidgetKit

@main
struct PhoneApp: App {
    var body: some Scene { WindowGroup { SetupView() } }
}

@MainActor
struct SetupView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @State private var readerKey = ""
    @State private var sourceName = ""
    @State private var connections = PhoneSync.connections
    @State private var widgetSources = Set(PhoneSync.widgetConnections.map(\.id))
    @State private var readings: [UUID: Readings] = [:]
    @State private var failures: [UUID: LocalizedStringKey] = [:]
    @State private var selectedProviders = Set(PhoneSync.visibleProviders)
    @State private var demoMode = PhoneSync.isDemo
    @State private var status: LocalizedStringKey?
    @State private var editing: PhoneSync.Connection?
    @State private var reconnecting: PhoneSync.Connection?
    @State private var editedName = ""
    @State private var busy = false
    @State private var saving = false

    private var visibleProviders: [UsageSource] {
        UsageSource.allCases.filter(selectedProviders.contains)
    }

    var body: some View {
        NavigationStack {
            Form {
                if demoMode {
                    Section { limits(PhoneSync.cached) } header: { Text("Demo data") }
                } else if connections.isEmpty {
                    Section { Text("No sources connected").foregroundStyle(.secondary) }
                } else {
                    ForEach(connections) { connection in
                        let snapshot = readings[connection.id] ?? PhoneSync.cached(connection)
                        Section {
                            limits(snapshot)
                            if let failure = failures[connection.id] {
                                Text(failure).foregroundStyle(.secondary)
                            }
                            Button("Rename source") {
                                editedName = connection.name
                                editing = connection
                            }
                            Button("Reconnect source") {
                                reconnecting = connection
                                sourceName = ""
                                readerKey = ""
                                status = nil
                            }
                            .disabled(saving)
                            Button("Remove source", role: .destructive) { remove(connection) }
                                .disabled(saving)
                        } header: {
                            sourceTitle(connection)
                        } footer: {
                            Text(snapshot.display == nil
                                 ? "Top: limit used. Bottom: days elapsed."
                                 : "Top: limit used. Bottom: work time elapsed.")
                        }
                    }
                }
                Section {
                    if let reconnecting {
                        sourceTitle(reconnecting).foregroundStyle(.secondary)
                        Button("Cancel") { cancelReconnect() }.disabled(saving)
                    } else {
                        TextField("Source name", text: $sourceName)
                    }
                    SecureField(reconnecting == nil ? "Pairing code or reader key" : "Pairing code", text: $readerKey)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .submitLabel(.done)
                        .onSubmit { Task { await saveKey() } }
                    Button(reconnecting == nil ? "Connect source" : "Reconnect source") { Task { await saveKey() } }
                        .disabled(saving || readerKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let status { Text(status).foregroundStyle(.secondary) }
                } header: {
                    Text("Sources")
                } footer: {
                    Text("Use a code from AIPacebar on your Mac or from the Ubuntu collector. A new code can also reconnect an existing source.")
                }
                if !connections.isEmpty {
                    Section {
                        ForEach(connections) { connection in
                            Toggle(isOn: widgetSourceBinding(connection.id)) {
                                sourceTitle(connection)
                            }
                            .disabled(widgetSources.count >= PhoneSync.widgetSourceLimit
                                      && !widgetSources.contains(connection.id))
                        }
                    } header: {
                        Text("Widget sources")
                    } footer: {
                        Text("Choose up to two sources to show together.")
                    }
                }
                Section {
                    ForEach(UsageSource.allCases, id: \.self) { source in
                        Toggle(source.title, isOn: providerBinding(source))
                    }
                } header: {
                    Text("Show on iPhone")
                } footer: {
                    Text("This also controls your iPhone widgets.")
                }
                Section {
                    Button(demoMode ? "Exit demo" : "Try demo") {
                        demoMode.toggle()
                        PhoneSync.setDemo(demoMode)
                        reloadWidget()
                        Task { await refresh() }
                    }
                    .disabled(saving)
                    Text("Add an AIPacebar widget in Today View, on the Home Screen, or below the Lock Screen clock.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("AIPacebar")
            .alert("Rename source", isPresented: Binding(get: { editing != nil },
                                                         set: { if !$0 { editing = nil } })) {
                TextField("Source name", text: $editedName)
                Button("Save") {
                    if let editing {
                        do {
                            try PhoneSync.rename(editing.id, editedName)
                            if widgetSources.contains(editing.id) { reloadWidget() }
                        } catch {
                            status = "Could not rename this source"
                        }
                    }
                    editing = nil
                    reloadConnections()
                }
                Button("Cancel", role: .cancel) { editing = nil }
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await PhoneSync.migrateIfNeeded()
                reloadConnections()
                while !Task.isCancelled {
                    if !saving { await refresh() }
                    do { try await Task.sleep(for: .seconds(60)) }
                    catch { return }
                }
            }
            .refreshable { await refresh() }
        }
    }

    private func sourceTitle(_ source: PhoneSync.Connection) -> Text {
        if !source.name.isEmpty { return Text(verbatim: source.name) }
        if connections.first?.id == source.id { return Text("Source 1") }
        let number = (connections.firstIndex { $0.id == source.id } ?? 0) + 1
        return Text("Source \(number)")
    }

    private func limits(_ snapshot: Readings) -> some View {
        let resets = visibleProviders.compactMap { snapshot[$0]?.resetAt }
        return TimelineView(ResetTimeline(resets: resets)) { context in
            VStack(spacing: 8) {
                if visibleProviders.isEmpty {
                    Text("No providers selected").foregroundStyle(.secondary)
                }
                ForEach(visibleProviders, id: \.self) { source in
                    let reading = snapshot[source]
                    VStack(alignment: .leading, spacing: 4) {
                        PhonePill(source: source, reading: reading, date: context.date,
                                  display: snapshot.display?.settings, height: 42, demo: demoMode)
                        VStack(alignment: .leading, spacing: 2) {
                            if let reading {
                                resetCaption(reading.resetAt, now: context.date)
                                if reading.resetAt <= context.date {
                                    Text("Waiting for the next reading after reset")
                                } else if reading.staleAt <= context.date {
                                    Text("Reading is out of date")
                                }
                            } else {
                                Text("No reading yet")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func resetCaption(_ reset: Date, now: Date) -> Text {
        let date = formattedResetDate(reset, locale: locale, calendar: calendar, timeZone: timeZone)
        guard reset > now else { return Text("Reset was due on \(date)") }

        let seconds = (reset.timeIntervalSince(now) / 60).rounded(.up) * 60
        let remaining = Duration.seconds(seconds).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2)
                .locale(locale)
        )
        return Text("Resets in \(remaining) (\(date))")
    }

    private func providerBinding(_ source: UsageSource) -> Binding<Bool> {
        Binding(get: { selectedProviders.contains(source) }, set: { enabled in
            if enabled { selectedProviders.insert(source) }
            else { selectedProviders.remove(source) }
            PhoneSync.saveVisibleProviders(selectedProviders)
            reloadWidget()
        })
    }

    private func reloadWidget() { WidgetCenter.shared.reloadTimelines(ofKind: "CodexRemaining") }

    private func widgetSourceBinding(_ id: UUID) -> Binding<Bool> {
        Binding(get: { widgetSources.contains(id) }, set: { visible in
            if visible { widgetSources.insert(id) }
            else { widgetSources.remove(id) }
            PhoneSync.selectWidgetSources(widgetSources)
            widgetSources = Set(PhoneSync.widgetConnections.map(\.id))
            reloadWidget()
            Task { await PhoneSync.registerIfNeeded() }
        })
    }

    private func reloadConnections() {
        connections = PhoneSync.connections
        widgetSources = Set(PhoneSync.widgetConnections.map(\.id))
    }

    private func remove(_ connection: PhoneSync.Connection) {
        do {
            try PhoneSync.remove(connection)
        } catch {
            status = "Could not remove this source"
            return
        }
        if reconnecting?.id == connection.id { cancelReconnect() }
        readings.removeValue(forKey: connection.id)
        failures.removeValue(forKey: connection.id)
        reloadConnections()
        reloadWidget()
        Task { await PhoneSync.registerIfNeeded() }
    }

    private func cancelReconnect() {
        reconnecting = nil
        readerKey = ""
        status = nil
    }

    private func saveKey() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            try await PhoneSync.connect(readerKey, name: sourceName, replacing: reconnecting?.id)
            if let reconnecting {
                readings.removeValue(forKey: reconnecting.id)
                failures.removeValue(forKey: reconnecting.id)
            }
            reconnecting = nil
            readerKey = ""
            sourceName = ""
            status = nil
            demoMode = false
            reloadConnections()
            reloadWidget()
            await refresh()
        } catch PhoneSync.Failure.unauthorized {
            status = "Reader key was rejected"
        } catch PhoneSync.Failure.settings {
            status = "Check the reader key"
        } catch PhoneSync.Failure.conflict {
            status = "This code or key cannot connect the selected source."
        } catch {
            status = "Could not connect. Check your internet connection and try again."
        }
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        if !demoMode {
            // Bound concurrency to avoid a large source list tripping the cloud burst limit.
            let batch = PhoneSync.connections
            for offset in stride(from: 0, to: batch.count, by: 4) {
                if Task.isCancelled { break }
                await withTaskGroup(of: Void.self) { group in
                    for source in batch[offset ..< min(offset + 4, batch.count)] {
                        group.addTask { await refresh(source) }
                    }
                }
            }
        }
        await PhoneSync.registerIfNeeded()
    }

    private func refresh(_ source: PhoneSync.Connection) async {
        do {
            let value = try await PhoneSync.latest(source)
            guard !demoMode, PhoneSync.connections.contains(where: { $0.id == source.id && $0.readerKey == source.readerKey })
            else { return }
            let changed = value.hasDisplayChanges(from: readings[source.id] ?? .init())
            readings[source.id] = value
            failures[source.id] = nil
            if changed, widgetSources.contains(source.id) { reloadWidget() }
        } catch {
            guard !demoMode, PhoneSync.connections.contains(where: { $0.id == source.id && $0.readerKey == source.readerKey })
            else { return }
            if case PhoneSync.Failure.unauthorized = error {
                readings[source.id] = .init()
                failures[source.id] = "Source access was revoked. Reconnect it with a new code."
                if widgetSources.contains(source.id) { reloadWidget() }
            } else {
                failures[source.id] = "Could not refresh this source"
            }
        }
    }
}

private struct ResetTimeline: TimelineSchedule {
    let resets: [Date]

    func entries(from startDate: Date, mode: Mode) -> some Sequence<Date> {
        let sortedResets = resets.sorted()
        return sequence(first: startDate) { date in
            let nextMinute = date.addingTimeInterval(60)
            return sortedResets.first { date < $0 && $0 < nextMinute } ?? nextMinute
        }
    }
}

private func formattedResetDate(_ reset: Date, locale: Locale, calendar: Calendar, timeZone: TimeZone) -> String {
    let format = Date.FormatStyle(date: .abbreviated, time: .shortened,
                                  locale: locale, calendar: calendar, timeZone: timeZone)
    let resetOffset = timeZone.secondsFromGMT(for: reset)
    let hasRepeatedTime = [-86_400.0, 86_400.0].contains { interval in
        let otherOffset = timeZone.secondsFromGMT(for: reset.addingTimeInterval(interval))
        guard otherOffset != resetOffset else { return false }
        // Shifting by the difference preserves the local clock time if the other offset is in effect.
        let otherDate = reset.addingTimeInterval(Double(resetOffset - otherOffset))
        return timeZone.secondsFromGMT(for: otherDate) == otherOffset
    }
    return reset.formatted(hasRepeatedTime ? format.timeZone(.localizedGMT(.short)) : format)
}
