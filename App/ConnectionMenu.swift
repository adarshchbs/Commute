import AppKit
import SwiftUI

@MainActor
final class ConnectionMonitor: ObservableObject {
    @Published var enabled = UserDefaults.standard.bool(forKey: Connection.enabledKey) {
        didSet {
            #if !SCREENSHOT
            UserDefaults.standard.set(enabled, forKey: Connection.enabledKey)
            #endif
            sample = nil
            nextProbe = .distantPast
        }
    }
    @Published var background = UserDefaults.standard.bool(forKey: Connection.backgroundKey) {
        didSet {
            #if !SCREENSHOT
            UserDefaults.standard.set(background, forKey: Connection.backgroundKey)
            #endif
            nextProbe = .distantPast
        }
    }
    @Published var retry = UserDefaults.standard.bool(forKey: Connection.retryKey) {
        didSet {
            #if !SCREENSHOT
            UserDefaults.standard.set(retry, forKey: Connection.retryKey)
            #endif
        }
    }
    @Published var sample: LinkSample?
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
        if enabled { log.record("monitor-ready") }
        var lastContext = ""
        var initialCheck = enabled
        while !Task.isCancelled {
            let closed = enabled && Connection.marked
            if closed && activity == nil {
                activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                    reason: "Check the connection during an active Commute session")
                nextProbe = .distantPast
                log.record("monitor-started")
            } else if !closed { closeSession() }
            if enabled && (initialCheck || closed || visible || background) {
                initialCheck = false
                let routes = Connection.routes()
                let route = routes.any
                if closed && retry && !route {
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
                let context = closed ? "session" : visible ? "menu" : background ? "awake" : "launch"
                if Date() >= nextProbe || context != lastContext || sample?.routes != routes {
                    let result = await Connection.sample(routes)
                    guard enabled else { continue }
                    // Keep measurements that straddle a transition out of outage counts.
                    guard routes == Connection.routes(), closed == Connection.marked else {
                        log.record("transition during check")
                        sample = nil
                        nextProbe = .distantPast
                        try await Task.sleep(for: .seconds(1))
                        continue
                    }
                    let changed = result != sample || lastContext != context
                    sample = result
                    lastContext = context
                    log.record(context + " " + result.record)
                    let interval: TimeInterval = closed || visible ? 20 : 60
                    nextProbe = Date().addingTimeInterval(result.healthy ? interval : changed ? 6 : min(interval, 15))
                }
            }
            try await Task.sleep(for: .seconds(closed || visible ? 2 : 4))
        }
    }
}

struct ConnectionMenu: View {
    @ObservedObject var monitor: ConnectionMonitor
    private func path(_ name: String, _ result: PathCheck) -> some View {
        let absent = result.primary == .absent
        return Label(name + " " + result.label, systemImage: result.reachable ? "checkmark.circle.fill" :
                     absent ? "minus.circle" : "exclamationmark.triangle.fill")
            .foregroundStyle(result.reachable ? Color.green : absent ? .secondary : .orange)
            .help("Apple HTTPS first, Cloudflare if needed. No route means macOS has no route for this protocol.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Toggle("Monitor internet & T3", isOn: $monitor.enabled)
                    .help("Check IPv4 and IPv6 using Apple HTTPS and confirm failures with Cloudflare. Check T3 locally.")
                Spacer()
                if monitor.enabled {
                    Button("Log") { NSWorkspace.shared.open(Connection.log) }
                        .disabled(!FileManager.default.fileExists(atPath: Connection.log.path))
                        .accessibilityLabel("Open connection log")
                }
            }
            if monitor.enabled {
                if let sample = monitor.sample {
                    HStack(spacing: 14) {
                        path("IPv4", sample.v4)
                        path("IPv6", sample.v6)
                    }.font(.caption)
                }
                Label(monitor.sample?.detail ?? "Checking connection…",
                      systemImage: monitor.sample?.relayReady == true ? "checkmark.circle" : "network")
                    .foregroundStyle(monitor.sample?.relayReady == false ? Color.orange : .secondary)
                    .font(.caption)
                    .help("Relay links reflect the Mac’s tunnel connections. Phone sign-in is separate.")
                Toggle("Keep checking while awake", isOn: $monitor.background)
                    .help("Check about once a minute outside sessions, even with the menu closed. Never keeps the Mac awake.")
                Toggle("Retry saved Wi-Fi if disconnected", isOn: $monitor.retry)
                    .help("During a closed session, retry only when Wi-Fi and all routes are down. If network names are unavailable, macOS Auto-Join handles reconnection.")
            }
        }
        .controlSize(.small)
        #if !SCREENSHOT
        .onAppear { monitor.visible = true }
        .onDisappear { monitor.visible = false }
        #endif
    }
}
