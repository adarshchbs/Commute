import AppKit
import SwiftUI
import CoreLocation

@MainActor
final class ConnectionMonitor: ObservableObject {
    @Published var enabled = UserDefaults.standard.bool(forKey: Connection.enabledKey) {
        didSet {
            #if !SCREENSHOT
            UserDefaults.standard.set(enabled, forKey: Connection.enabledKey)
            if enabled && retry { checkPermission() }
            #endif
            sample = nil
            nextProbe = .distantPast
        }
    }
    @Published var retry = UserDefaults.standard.bool(forKey: Connection.retryKey) {
        didSet {
            #if !SCREENSHOT
            UserDefaults.standard.set(retry, forKey: Connection.retryKey)
            if enabled && retry { checkPermission() }
            #endif
        }
    }
    @Published var sample: LinkSample?
    @Published private(set) var needsPermission = false
    private lazy var location = CLLocationManager()
    private func checkPermission() {
        if location.authorizationStatus == .notDetermined {
            location.requestWhenInUseAuthorization()
        }
    }
    private func updatePermission() {
        let status = location.authorizationStatus
        let blocked = status != .authorizedAlways
        if blocked != needsPermission { needsPermission = blocked }
    }
    var visible = false {
        didSet { if visible { nextProbe = .distantPast; sample = nil } }
    }
    private var nextProbe = Date.distantPast
    private var policy = RejoinPolicy()
    private var log = ConnectionLog()
    private var attempt = 0
    private var activity: NSObjectProtocol?

    private func closeSession() {
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
            log.record("monitor-ended")
        }
        policy = RejoinPolicy()
        attempt = 0
    }

    // The app starts one monitor for its entire lifetime.
    func run() async throws {
        defer { closeSession() }
        if enabled {
            log.record("monitor-ready")
            if retry { checkPermission() }
        }
        var lastBlocked: Bool?
        var initialCheck = enabled
        while !Task.isCancelled {
            if enabled && retry {
                updatePermission()
                if lastBlocked != needsPermission {
                    log.record(needsPermission ? "wifi-permission-needed" : "wifi-permission-granted")
                    lastBlocked = needsPermission
                }
            }
            let closed = enabled && Connection.marked
            if closed && activity == nil {
                activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                    reason: "Check the connection during an active Commute session")
                nextProbe = .distantPast
                log.record("monitor-started")
            } else if !closed { closeSession() }
            if enabled && (initialCheck || closed || visible) {
                initialCheck = false
                let route = Connection.hasRoute()
                if closed && retry && !needsPermission && !route {
                    let offline = await Task.detached {
                        Connection.wifiDevice().map(Connection.disconnected) ?? false
                    }.value
                    if policy.shouldRetry(at: ProcessInfo.processInfo.systemUptime, active: closed,
                                          selected: retry, route: route, disconnected: offline) {
                        let index = attempt
                        let result = await Task.detached { Connection.rejoin(attempt: index) }.value
                        log.record(result)
                        attempt += 1
                        nextProbe = .distantPast
                    }
                } else {
                    policy = RejoinPolicy()
                    attempt = 0
                }
                if Date() >= nextProbe || sample?.route != route {
                    let result = await Task.detached { Connection.sample() }.value
                    if enabled {
                        sample = result
                        log.record((closed ? "session " : "menu ") + result.record)
                        nextProbe = Date().addingTimeInterval(result.healthy ? 20 : 6)
                    }
                }
            }
            try await Task.sleep(for: .seconds(closed || visible ? 2 : 4))
        }
    }
}

struct ConnectionMenu: View {
    @ObservedObject var monitor: ConnectionMonitor
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Toggle("Check T3 connection", isOn: $monitor.enabled)
                    .help("Check Apple HTTPS, local T3 and its Cloudflare relay here and during a session.")
                Spacer()
                if monitor.enabled {
                    Button("Log") { NSWorkspace.shared.open(Connection.log) }
                        .disabled(!FileManager.default.fileExists(atPath: Connection.log.path))
                        .accessibilityLabel("Open connection log")
                }
            }
            if monitor.enabled {
                Label(monitor.sample?.detail ?? "Checking connection…",
                      systemImage: monitor.sample?.healthy == true ? "checkmark.circle" : "network")
                    .foregroundStyle(monitor.sample?.healthy == false ? Color.orange : .secondary)
                    .font(.caption)
                    .help("Relay links reflect the Mac’s tunnel connections. Phone sign-in is separate.")
                Toggle("Retry saved Wi-Fi if disconnected", isOn: $monitor.retry)
                    .help("Only while the lid is closed and both the network route and Wi-Fi link are down. macOS handles saved credentials.")
                if monitor.retry && monitor.needsPermission {
                    Button("Allow Wi-Fi names in Location Services…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                            NSWorkspace.shared.open(url)
                        }
                    }.buttonStyle(.link).font(.caption)
                }
            }
        }
        .controlSize(.small)
        #if !SCREENSHOT
        .onAppear { monitor.visible = true }
        .onDisappear { monitor.visible = false }
        #endif
    }
}
