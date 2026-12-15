import AppKit
import CoreServices
import SwiftUI

@MainActor
final class Model: ObservableObject {
    let connection = ConnectionMonitor()
    @Published var snapshot: Snapshot?
    @Published var limits = Limits()
    @Published var session: Session?
    @Published var readError: String?
    @Published var saveError: String?
    @Published var logError: String?
    @Published var coolingDuration: Cooling.Duration = .six
    @Published var changingFans = false
    @Published var fanError: String?
    private var changes = 0

    func setCooling(_ duration: Cooling.Duration?) async {
        let start = duration != nil
        guard !changingFans else { return }
        changingFans = true
        defer { changingFans = false }
        fanError = nil
        do {
            try Cooling.request(duration)
            for _ in 0..<5 {
                try await Task.sleep(for: .milliseconds(350))
                await refresh()
                if let fans = snapshot?.cooling, fans.active == start { return }
            }
            fanError = start ? "Fans didn’t start. Check the session log." : "Couldn’t confirm automatic fan control. Check the session log."
        } catch is CancellationError {
            return
        } catch {
            fanError = error.localizedDescription
        }
    }

    func refresh() async {
        let version = changes
        do {
            let value = try await Task.detached { try Snapshot.read() }.value
            guard version == changes else { return }
            snapshot = value
            if value.valid { limits = value.limits }
            readError = nil
        } catch {
            snapshot = nil
            readError = error.localizedDescription
        }
        do {
            session = try await Task.detached { try Session.readLog() }.value
            logError = nil
        } catch {
            logError = error.localizedDescription
        }
    }

    func save(_ value: Limits) {
        do {
            try value.write()
            changes += 1
            limits = value
            saveError = nil
            Task { await refresh() }
        } catch {
            saveError = error.localizedDescription
        }
    }

    func setting<T>(_ keyPath: WritableKeyPath<Limits, T>) -> Binding<T> {
        Binding(get: { self.limits[keyPath: keyPath] }, set: { newValue in
            var updated = self.limits
            updated[keyPath: keyPath] = newValue
            self.save(updated)
        })
    }
}

// The panel uses Finder’s artwork. macOS tints the menu bar silhouette.
@MainActor
private enum AppIcon {
    static let artwork: NSImage = {
        guard let file = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
              let url = Bundle.main.url(forResource: file, withExtension: nil),
              let image = NSImage(contentsOf: url), image.isValid else {
            preconditionFailure("Missing or unreadable application icon")
        }
        image.isTemplate = false
        return image
    }()

    static let menu: NSImage = {
        guard let url = Bundle.main.url(forResource: "EveningStarTemplate", withExtension: "svg"),
              let image = NSImage(contentsOf: url), image.isValid else {
            preconditionFailure("Missing or unreadable menu bar icon")
        }
        image.isTemplate = true
        return image
    }()
}

#if !SCREENSHOT
@main
struct CommuteMenu: App {
    @StateObject private var model: Model
    @StateObject private var updates = UpdateModel()

    init() {
        let model = Model()
        _model = StateObject(wrappedValue: model)
        // The monitor must survive dismissal of both the panel and its label.
        Task {
            do { try await model.connection.run() }
            catch is CancellationError { return }
            catch { model.readError = error.localizedDescription }
        }
        // launchd starts our executable directly, outside Launch Services.
        let status = LSRegisterURL(Bundle.main.bundleURL as CFURL, true)
        if status != noErr { NSLog("Commute registration failed (%d)", status) }
        NSApplication.shared.applicationIconImage = AppIcon.artwork
    }

    var body: some Scene {
        MenuBarExtra {
            Panel(updates: updates, model: model)
        } label: {
            Image(nsImage: AppIcon.menu)
                .renderingMode(.template)
                .accessibilityLabel(model.limits.enabled ? "Commute" : "Commute paused")
                .help(model.limits.enabled ? "Commute" : "Commute paused")
                .task {
                    await model.refresh()
                    while !Task.isCancelled {
                        await updates.check(manual: false)
                        do { try await Task.sleep(for: .seconds(3600)) }
                        catch { return }
                    }
                }
        }
        .menuBarExtraStyle(.window)
    }
}

#endif

struct Panel: View {
    @ObservedObject var updates: UpdateModel
    @ObservedObject var model: Model
    private var data: Snapshot? { model.snapshot }
    private var ready: Bool { data?.reason == "ready" || data?.reason == "session active" }
    private var statusColor: Color { ready ? .green : (data?.reason == "paused" ? .secondary : .orange) }
    private let teal = Color(nsColor: .systemTeal)
    private var lowPowerNote: String {
        guard let data else { return "Checking power settings…" }
        guard data.automaticLowPower == true else {
            return "Update the helper to switch to Low Power Mode automatically. Until then, turn it on in Battery Settings."
        }
        if !model.limits.enabled { return "Paused. Closing the lid leaves your power settings unchanged." }
        return "On battery, Commute turns on Low Power Mode when the lid closes and restores your setting afterward. Keep vents clear."
    }
    private var minuteRange: ClosedRange<Int> {
        // Earlier helpers reject records above two hours.
        data?.maxMinutes == 240 ? Limits.minuteRange : 5...120
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 6) {
                Image(nsImage: AppIcon.artwork)
                    .renderingMode(.original).resizable().frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Commute").font(.system(size: 17, weight: .semibold))
                        Text(UpdateModel.current).font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 5) {
                        Circle().fill(statusColor).frame(width: 7, height: 7)
                        Text(model.readError != nil ? "Helper unavailable" : data?.title ?? "Checking Mac…")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Toggle("Automatic on lid close", isOn: model.setting(\.enabled))
                    .labelsHidden().toggleStyle(.switch).tint(teal)
                    .help("Keep working when you close the lid on battery power")
                    .disabled(data?.valid != true)
            }
            if let error = model.saveError ?? model.readError {
                Text(error).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 0) {
                metric("Battery", "battery.75percent", data.map { $0.battery < 0 ? "—" : "\($0.battery)%" } ?? "—")
                Divider().frame(height: 32)
                metric("Pack temp", "thermometer.medium", data.map { $0.heat > 0 ? String(format: "%.1f°C", $0.heat) : "—" } ?? "—")
                    .help("Highest battery reading from TB0T, TB1T and TB2T")
                Divider().frame(height: 32)
                metric("Low Power", "leaf", data.map { $0.low ? "On" : "Off" } ?? "—")
                    .help("Current macOS power mode")
            }
            .padding(.vertical, 11)
            .background(teal.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            if let fans = data?.cooling, fans.state == "session" {
                Label(fans.detail, systemImage: "fanblades").font(.callout)
                Divider()
            } else if let fans = data?.cooling, fans.state != nil {
                HStack(spacing: 9) {
                    Image(systemName: "fanblades").foregroundStyle(fans.active ? teal : .secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(fans.active ? "Pre-cooling" : "Pre-cool").font(.headline)
                        Text(model.fanError ?? fans.detail)
                            .font(.caption).monospacedDigit()
                            .foregroundStyle(model.fanError == nil ? Color.secondary : .orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if fans.state == "ready" && fans.supportsSix {
                        Picker("Pre-cool duration", selection: $model.coolingDuration) {
                            ForEach(Cooling.Duration.allCases, id: \.self) { duration in
                                Text("\(duration.rawValue) min").tag(duration)
                            }
                        }
                        .labelsHidden().pickerStyle(.segmented).controlSize(.small)
                        .fixedSize().disabled(model.changingFans)
                    }
                    Button(fans.active ? "Stop" : "Start") {
                        let duration = fans.active ? nil : fans.duration(for: model.coolingDuration)
                        Task { await model.setCooling(duration) }
                    }
                    .disabled(model.changingFans || (!fans.active && fans.state != "ready"))
                    .accessibilityLabel(fans.active ? "Stop pre-cooling" : "Start pre-cooling")
                }
                Divider()
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Sleep at the first limit").font(.headline)
                    Spacer()
                    Button("Reset") {
                        var defaults = Limits()
                        defaults.enabled = model.limits.enabled
                        model.save(defaults)
                    }.buttonStyle(.link).font(.callout)
                    .disabled(model.limits == Limits(enabled: model.limits.enabled))
                    .help("Restore 2 hours, 50% and 35°C")
                }
                limit("Time closed", "timer", model.limits.durationLabel, model.setting(\.minutes), minuteRange, 5)
                limit("Battery reserve", "battery.50percent", "\(model.limits.reserve)%", model.setting(\.reserve), Limits.reserveRange, 5)
                limit("Battery temperature", "thermometer.medium", "\(model.limits.temperature)°C", model.setting(\.temperature),
                      data?.temperatureRange ?? 30...35, 1)
            }
            .disabled(data?.valid != true)
            Text(lowPowerNote)
                .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Last session").font(.callout.weight(.medium))
                    Text(model.logError ?? model.session?.summary ?? "No completed session")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button { NSWorkspace.shared.open(logURL) } label: {
                    Image(systemName: "doc.plaintext")
                }.help("Open session log").accessibilityLabel("Open session log")
            }
            Divider()
            ConnectionMenu(monitor: model.connection)
            Divider()
            UpdateMenu(updates: updates)
            Divider()
            HStack {
                Button("Battery Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Spacer()
                Button("Quit Menu") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q").help("Quits the menu only. Use the switch to pause automatic activation.")
            }
            .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary)
        }
        .padding(16).frame(width: 344).fixedSize(horizontal: false, vertical: true)
        .task {
            #if !SCREENSHOT
            while !Task.isCancelled {
                await model.refresh()
                do { try await Task.sleep(for: .seconds(data?.cooling?.active == true ? 1 : 4)) }
                catch is CancellationError { return }
                catch { model.readError = error.localizedDescription; return }
            }
            #endif
        }
    }

    private func metric(_ name: String, _ icon: String, _ value: String) -> some View {
        VStack(spacing: 5) {
            Label(name, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
        }.frame(maxWidth: .infinity)
    }

    private func limit(_ title: String, _ icon: String, _ value: String, _ binding: Binding<Int>,
                       _ range: ClosedRange<Int>, _ step: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary)
            Text(title)
            Spacer()
            Text(value).monospacedDigit().fontWeight(.medium)
            Stepper(title, value: binding, in: range, step: step)
                .labelsHidden().accessibilityValue(value)
        }
    }
}
