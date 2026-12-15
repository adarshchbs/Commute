import Foundation
import SystemConfiguration
import CoreWLAN

// The menu owns networking. The root helper never accepts an SSID or a URL.
struct LinkSample: Equatable, Sendable {
    var route: Bool
    var internet: Bool
    var server: Bool
    var edges: Int?
    var healthy: Bool { route && internet && server && (edges ?? 0) > 0 }
    var detail: String {
        if !route { return "No network route" }
        if !internet { return "Internet check failed" }
        if !server { return "Internet OK · T3 server unavailable" }
        guard let edges else { return "Internet OK · Relay unverified" }
        return edges == 0 ? "Internet OK · Relay reconnecting" : "Internet OK · \(edges) relay link\(edges == 1 ? "" : "s")"
    }
    var record: String {
        "route=\(route) https=\(internet) server=\(server) edges=\(edges.map(String.init) ?? "unknown")"
    }
}

struct RejoinPolicy {
    private var due: TimeInterval?
    private var delay: TimeInterval = 5
    mutating func shouldRetry(at time: TimeInterval, active: Bool, selected: Bool,
                              route: Bool, disconnected: Bool) -> Bool {
        guard active, selected, !route, disconnected else {
            self = RejoinPolicy()
            return false
        }
        guard let due else { self.due = time + delay; return false }
        guard time >= due else { return false }
        delay = min(60, delay * 2)
        self.due = time + delay
        return true
    }
}

enum Connection {
    static let marker = "/Library/PrivilegedHelperTools/local.commute-sleep.active"
    static let log = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Commute-connection.log")
    static let enabledKey = "checkT3Connection"
    static let retryKey = "retrySavedWiFi"
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static var marked: Bool { FileManager.default.fileExists(atPath: marker) }

    private static func command(_ executable: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return nil }
        let timeout = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12, execute: timeout)
        defer { timeout.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // Fail closed if the system configuration service can't confirm a loss.
    static func hasRoute() -> Bool {
        guard let store = SCDynamicStoreCreate(nil, "Commute" as CFString, nil, nil),
              let values = SCDynamicStoreCopyMultiple(store, ["State:/Network/Global/IPv4",
                 "State:/Network/Global/IPv6"] as CFArray, nil) as? [String: [String: Any]] else { return true }
        return values.values.contains { $0["PrimaryInterface"] != nil || $0["Router"] != nil }
    }

    static func wifiDevice() -> String? {
        guard let device = CWWiFiClient.shared().interface()?.interfaceName,
              device.hasPrefix("en"), Int(device.dropFirst(2)) != nil else { return nil }
        return device
    }
    // Only match saved, protected profiles with the same SSID bytes and
    // security type in the scan. macOS handles credentials and association.
    static func candidates(_ wifi: CWInterface, scan: Bool) -> [String] {
        guard let profiles = wifi.configuration()?.networkProfiles.array as? [CWNetworkProfile] else { return [] }
        let nearby: Set<CWNetwork>
        if scan, let results = try? wifi.scanForNetworks(withSSID: nil), !results.isEmpty {
            nearby = results
        } else {
            nearby = wifi.cachedScanResults() ?? []
        }
        var matches = [String: Int]()
        for profile in profiles {
            guard let name = profile.ssid, validName(name), let bytes = profile.ssidData,
                  profile.security != .none, profile.security != .unknown else { continue }
            for net in nearby where net.ssidData == bytes && net.supportsSecurity(profile.security) {
                guard !net.supportsSecurity(.none),
                      net.supportsSecurity(.wpa2Personal) || net.supportsSecurity(.wpa3Personal) ||
                      net.supportsSecurity(.wpa2Enterprise) || net.supportsSecurity(.wpa3Enterprise) else { continue }
                matches[name] = max(matches[name] ?? -128, net.rssiValue)
            }
        }
        return matches.sorted { a,b in
            a.value == b.value ? a.key < b.key : a.value > b.value
        }.map(\.key)
    }
    static func validName(_ name: String) -> Bool {
        (1...32).contains(name.utf8.count) && !name.hasPrefix("-") &&
            name.rangeOfCharacter(from: .controlCharacters) == nil
    }
    static func disconnected(_ device: String) -> Bool {
        guard CWWiFiClient.shared().interface(withName: device)?.powerOn() == true,
              let status = command("/sbin/ifconfig", [device]) else { return false }
        return status.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces) == "status: inactive" }
    }
    static func retryAllowed() -> Bool {
        marked && UserDefaults.standard.bool(forKey: enabledKey) &&
            UserDefaults.standard.bool(forKey: retryKey) &&
            (try? Snapshot.read().reason) == "session active"
    }
    static func rejoin(attempt: Int) -> String {
        guard let device = wifiDevice(), let wifi = CWWiFiClient.shared().interface(withName: device),
              retryAllowed(), disconnected(device), !hasRoute() else { return "retry-cancelled" }
        // macOS scans while auto-joining. Use those results first so a full
        // scan does not delay an already visible hotspot.
        var choices = attempt == 0 ? candidates(wifi, scan: false) : []
        if choices.isEmpty { choices = candidates(wifi, scan: true) }
        guard !choices.isEmpty else { return "no-saved-match" }
        // Do not dislodge a connection that recovered during the scan.
        guard retryAllowed(), disconnected(device), !hasRoute() else { return "retry-cancelled" }
        let output = command("/usr/sbin/networksetup", ["-setairportnetwork", device, choices[attempt % choices.count]])
        return output?.trimmingCharacters(in: .whitespacesAndNewlines) == "" ? "join-requested" : "join-failed"
    }
    private struct Runtime: Decodable { let pid: Int; let port: UInt16; let host: String }
    private struct Ready: Decodable { let readyConnections: Int }
    static func listener(_ output: String) -> UInt16? {
        let ports = output.split(separator: "\n").compactMap { line -> UInt16? in
            let prefix = "n127.0.0.1:"
            guard line.hasPrefix(prefix) else { return nil }
            return UInt16(line.dropFirst(prefix.count))
        }
        return ports.count == 1 && ports[0] > 0 ? ports[0] : nil
    }
    private static func relayPort(_ parent: Int) -> UInt16? {
        guard parent > 1, let result = command("/usr/bin/pgrep", ["-P", String(parent), "-x", "cloudflared"]),
              let pid = Int(result.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1,
              let path = command("/bin/ps", ["-p", String(pid), "-o", "comm="]),
              path.hasPrefix(home.appendingPathComponent(".t3/tools/cloudflared/").path + "/"),
              let sockets = command("/usr/sbin/lsof", ["-nP", "-a", "-p", String(pid),
                "-i4TCP@127.0.0.1", "-sTCP:LISTEN", "-Fn"]) else { return nil }
        return listener(sockets)
    }
    private static func get(_ url: String, local: Bool = true) -> String? {
        // No redirects, cookies, CLI config, auth headers or persisted bodies.
        var args = ["-q","-s","--connect-timeout","2","--max-time","4","--max-filesize","32768"]
        if local { args += ["--noproxy","*"] }
        guard let response = command("/usr/bin/curl", args + ["--write-out", "\\n%{http_code}", url]),
              response.hasSuffix("\n200") || (local && response.hasSuffix("\n503") && url.hasSuffix("/ready")) else { return nil }
        return String(response.dropLast(4))
    }
    static func sample() -> LinkSample {
        var sample = LinkSample(route: hasRoute(), internet: false, server: false, edges: nil)
        if sample.route {
            let response = get("https://www.apple.com/library/test/success.html", local: false)
            sample.internet = response?.contains("<BODY>Success</BODY>") == true
        }
        let file = home.appendingPathComponent(".t3/userdata/server-runtime.json")
        guard let bytes = try? Data(contentsOf: file),
              let runtime = try? JSONDecoder().decode(Runtime.self, from: bytes),
              runtime.host == "127.0.0.1", runtime.port > 0 else { return sample }
        if let descriptor = get("http://127.0.0.1:\(runtime.port)/.well-known/t3/environment"),
           let obj = try? JSONSerialization.jsonObject(with: Data(descriptor.utf8)) as? [String: Any] {
            sample.server = !obj.isEmpty
        }
        if let port = relayPort(runtime.pid), let result = get("http://127.0.0.1:\(port)/ready"),
           let ready = try? JSONDecoder().decode(Ready.self, from: Data(result.utf8)), ready.readyConnections >= 0 {
            sample.edges = ready.readyConnections
        }
        return sample
    }
}

// The log is local, bounded, and contains no network names, addresses or IDs.
struct ConnectionLog {
    private var previous = ""
    private var last = Date.distantPast
    mutating func record(_ value: String, at date: Date = Date(), url: URL = Connection.log) {
        guard value != previous || date.timeIntervalSince(last) >= 60 else { return }
        let fd = open(url.path, O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == getuid(), info.st_mode & 0o077 == 0, info.st_nlink == 1 else { return }
        if info.st_size > 512 * 1024 && ftruncate(fd, 0) != 0 { return }
        let line = Data("\(ISO8601DateFormatter().string(from: date)) \(value)\n".utf8)
        if line.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == line.count {
            previous = value
            last = date
        }
    }
}
