import Foundation
import SystemConfiguration
import CoreWLAN

// The menu owns networking. The root helper never accepts an SSID or a URL.
struct Routes: Equatable, Sendable {
    let v4, v6: Bool
    var any: Bool { v4 || v6 }
    static let unknown = Routes(v4: true, v6: true) // Probe both, never rejoin on a read error.
}

enum Probe: String, Sendable {
    case ok, absent, dns, connect, timeout, tls, response, error

    // curl can return an IPv4-mapped address on a forced IPv6 lookup. Check the
    // actual peer before accepting a result. Never write the address to disk.
    static func parse(_ output: String?, v6: Bool, secondary: Bool) -> Probe {
        guard let output, let split = output.lastIndex(of: "\n") else { return .error }
        let fields = output[split...].split(whereSeparator: \.isWhitespace)
        guard fields.count >= 2, let code = Int(fields[0]) else { return .error }
        switch code {
        case 6: return .dns
        case 7: return .connect
        case 28: return .timeout
        case 35, 51, 60: return .tls
        case 0: break
        default: return .error
        }
        guard fields.count == 3 else { return .error }
        var ip = in6_addr()
        if v6 {
            guard inet_pton(AF_INET6, String(fields[2]), &ip) == 1,
                  !withUnsafeBytes(of: ip, { $0.prefix(12).elementsEqual(Array(repeating: 0, count: 10) + [255, 255]) })
            else { return .error }
        } else if inet_pton(AF_INET, String(fields[2]), &ip) != 1 { return .error }
        let valid = secondary ? fields[1] == "204" :
            fields[1] == "200" && output[..<split].contains("<BODY>Success</BODY>")
        return valid ? .ok : .response
    }
}

struct PathCheck: Equatable, Sendable {
    let primary: Probe
    var secondary: Probe? = nil
    var reachable: Bool { primary == .ok || secondary == .ok }
    var record: String { primary.rawValue + (secondary.map { "/" + $0.rawValue } ?? "") }
    var label: String {
        if primary == .absent { return "no route" }
        if reachable { return "OK" }
        if primary == secondary {
            switch primary {
            case .dns: return "DNS failed"
            case .timeout: return "timeout"
            case .tls: return "TLS failed"
            default: break
            }
        }
        return "failed"
    }
}

struct LinkSample: Equatable, Sendable {
    let v4, v6: PathCheck
    var server: Bool
    var edges: Int?
    var routes: Routes { Routes(v4: v4.primary != .absent, v6: v6.primary != .absent) }
    var internet: Bool { v4.reachable || v6.reachable }
    var relayReady: Bool { server && (edges ?? 0) > 0 }
    var healthy: Bool {
        internet && (!routes.v4 || v4.reachable) && (!routes.v6 || v6.reachable) && relayReady
    }
    var detail: String {
        if !server { return "T3 server unavailable" }
        guard let edges else { return "T3 relay unverified" }
        return edges == 0 ? "T3 relay reconnecting" : "\(edges) T3 relay link\(edges == 1 ? "" : "s")"
    }
    var record: String {
        "route=\(routes.any) https=\(internet) ipv4=\(v4.record) ipv6=\(v6.record) server=\(server) edges=\(edges.map(String.init) ?? "unknown")"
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
    static let backgroundKey = "monitorWhileAwake"
    static let retryKey = "retrySavedWiFi"
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static var marked: Bool { FileManager.default.fileExists(atPath: marker) }

    private static func command(_ executable: String, _ arguments: [String], readFailure: Bool = false) -> String? {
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
        guard readFailure || process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // Fail closed if the system configuration service can't confirm a loss.
    static func routes() -> Routes {
        let v4 = "State:/Network/Global/IPv4", v6 = "State:/Network/Global/IPv6"
        guard let store = SCDynamicStoreCreate(nil, "Commute" as CFString, nil, nil),
              let values = SCDynamicStoreCopyMultiple(store, [v4, v6] as CFArray, nil)
                as? [String: [String: Any]] else { return .unknown }
        func present(_ key: String) -> Bool {
            values[key]?["PrimaryInterface"] != nil || values[key]?["Router"] != nil
        }
        return Routes(v4: present(v4), v6: present(v6))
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
        // macOS can withhold SSIDs. Never guess a network from signal strength
        // or a saved profile alone. Leave reconnection to Auto-Join in that case.
        guard nearby.contains(where: { $0.ssidData?.isEmpty == false }) else { return [] }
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
              retryAllowed(), disconnected(device), !routes().any else { return "retry-cancelled" }
        return retrySaved(attempt: attempt, lookup: { candidates(wifi, scan: $0) }) { name in
            // Do not dislodge a connection that recovered during the scan.
            guard retryAllowed(), disconnected(device), !routes().any else { return "retry-cancelled" }
            let output = command("/usr/sbin/networksetup", ["-setairportnetwork", device, name])
            return output?.trimmingCharacters(in: .whitespacesAndNewlines) == "" ? "join-requested" : "join-failed"
        }
    }

    static func retrySaved(attempt: Int, lookup: (Bool) -> [String], join: (String) -> String) -> String {
        // Try cached matches first while macOS is already scanning for Auto-Join.
        var choices = attempt == 0 ? lookup(false) : []
        if choices.isEmpty { choices = lookup(true) }
        guard !choices.isEmpty else { return "auto-join-only" }
        return join(choices[attempt % choices.count])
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
    // Ignore curl configuration and proxy environment overrides. No cookies or redirects.
    private static let curl = ["-q", "-s", "--noproxy", "*", "--connect-timeout", "2",
                               "--max-time", "4", "--max-filesize", "32768"]
    private static func get(_ url: String) -> String? {
        guard let response = command("/usr/bin/curl", curl + ["--write-out", "\n%{http_code}", url]),
              response.hasSuffix("\n200") || (response.hasSuffix("\n503") && url.hasSuffix("/ready")) else { return nil }
        return String(response.dropLast(4))
    }
    static func check(routed: Bool, probe: (Bool) -> Probe) -> PathCheck {
        guard routed else { return PathCheck(primary: .absent) }
        let first = probe(false)
        return PathCheck(primary: first, secondary: first == .ok ? nil : probe(true))
    }
    private static func path(routed: Bool, v6: Bool) -> PathCheck {
        check(routed: routed) { secondary in
            let url = secondary ? "https://cp.cloudflare.com/generate_204" : "https://www.apple.com/library/test/success.html"
            let result = command("/usr/bin/curl", curl + [v6 ? "-6" : "-4", "--write-out",
                "\n%{exitcode} %{http_code} %{remote_ip}", url], readFailure: true)
            return Probe.parse(result, v6: v6, secondary: secondary)
        }
    }
    static func sample(_ routes: Routes) async -> LinkSample {
        async let v4 = path(routed: routes.v4, v6: false)
        async let v6 = path(routed: routes.v6, v6: true)
        let local = t3()
        return await LinkSample(v4: v4, v6: v6, server: local.server, edges: local.edges)
    }
    private static func t3() -> (server: Bool, edges: Int?) {
        var sample: (server: Bool, edges: Int?) = (false, nil)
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
        // Keep the previous segment too, so rotation never erases an ongoing trip.
        if info.st_size >= 8 * 1024 * 1024 {
            guard rename(url.path, url.path + ".1") == 0 else { return }
            record(value, at: date, url: url)
            return
        }
        let line = Data("\(ISO8601DateFormatter().string(from: date)) \(value)\n".utf8)
        if line.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == line.count {
            previous = value
            last = date
        }
    }
}
