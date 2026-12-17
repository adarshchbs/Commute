import Foundation

func testConnection() throws {
    var policy = RejoinPolicy()
    func check(_ time: Double, active: Bool = true, selected: Bool = true, route: Bool = false, disconnected: Bool = true) -> Bool {
        policy.shouldRetry(at: time, active: active, selected: selected, route: route, disconnected: disconnected)
    }
    // Replay the observed 51-second gap, then an outage of the relay alone.
    precondition(!check(0) && !check(4) && check(5))
    precondition(!check(14) && check(15) && !check(34) && check(35))
    precondition(!check(51, route: true) && !check(90, route: true))
    precondition(!check(100) && !check(106, disconnected: false))
    precondition(!check(110) && !check(116, active: false))
    precondition(!check(120) && !check(126, selected: false))
    precondition(!check(130) && check(135))
    precondition(Connection.listener("p123\nf5\nn127.0.0.1:58211\n") == 58211)
    precondition(Connection.listener("n0.0.0.0:7000") == nil)
    precondition(Connection.listener("n127.0.0.1:10\nn127.0.0.1:20") == nil)
    precondition(!Connection.validName("-help") && !Connection.validName("a\nb"))
    precondition(!Connection.validName(String(repeating: "x", count: 33)))
    precondition(Connection.validName("Test hotspot"))
    // Unavailable names or no visible saved match must leave Auto-Join alone.
    var scans: [Bool] = []
    let unavailable = Connection.retrySaved(attempt: 0, lookup: { scan in
        scans.append(scan)
        return []
    }, join: { _ in fatalError("No verified network to join") })
    precondition(unavailable == "auto-join-only" && scans == [false, true])
    let cached = Connection.retrySaved(attempt: 0, lookup: { scan in
        precondition(!scan)
        return ["Saved"]
    }, join: { $0 })
    precondition(cached == "Saved")
    let visible = Connection.retrySaved(attempt: 1, lookup: { scan in
        precondition(scan)
        return ["First", "Second"]
    }, join: { $0 })
    precondition(visible == "Second")
    var sample = LinkSample(v4: PathCheck(primary: .ok), v6: PathCheck(primary: .ok), server: true, edges: 4)
    precondition(sample.healthy)
    sample.edges = 0
    precondition(!sample.healthy && sample.detail.contains("reconnecting"))
    sample.edges = nil
    precondition(!sample.healthy && sample.detail.contains("unverified"))
    let body = "<BODY>Success</BODY>\n0 200 "
    precondition(Probe.parse(body + "192.0.2.1", v6: false, secondary: false) == .ok)
    precondition(Probe.parse(body + "2001:db8::1", v6: true, secondary: false) == .ok)
    precondition(Probe.parse(body + "::ffff:192.0.2.1", v6: true, secondary: false) == .error)
    precondition(Probe.parse(body + "192.0.2.1", v6: true, secondary: false) == .error)
    precondition(Probe.parse("Login\n0 200 192.0.2.1", v6: false, secondary: false) == .response)
    precondition(Probe.parse("\n0 204 2001:db8::1", v6: true, secondary: true) == .ok)
    precondition(Probe.parse(nil, v6: true, secondary: false) == .error)
    for (code, outcome) in [(6, Probe.dns), (7, .connect), (28, .timeout), (60, .tls)] {
        precondition(Probe.parse("\n\(code) 000 ", v6: false, secondary: false) == outcome)
    }
    let missing = Connection.check(routed: false) { _ in fatalError("No probe without route") }
    let ok = Connection.check(routed: true) { backup in precondition(!backup); return .ok }
    let partial = Connection.check(routed: true) { backup in backup ? .ok : .dns }
    let failure = Connection.check(routed: true) { _ in .timeout }
    precondition(partial.reachable && partial.record == "dns/ok")
    func link(_ v4: PathCheck, _ v6: PathCheck) -> LinkSample {
        LinkSample(v4: v4, v6: v6, server: true, edges: 4)
    }
    let split = link(failure, ok)
    precondition(split.internet && !split.healthy && split.relayReady && split.routes.any)
    precondition(split.record.contains("ipv4=timeout/timeout ipv6=ok"))
    precondition(!check(300, route: split.routes.any) && !check(315, route: split.routes.any))
    precondition(!link(ok, failure).healthy && !link(failure, failure).internet)
    precondition(link(ok, missing).healthy && link(missing, ok).healthy)
    precondition(!link(missing, missing).routes.any && !link(missing, missing).healthy)
    sample = split
    let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(UUID().uuidString)
    var log = ConnectionLog()
    let start = Date()
    for offset in [0.0, 1.0, 60.0] { log.record(sample.record, at: start.addingTimeInterval(offset), url: url) }
    let contents = try String(contentsOf: url, encoding: .utf8)
    precondition(contents.split(separator: "\n").count == 2)
    log.record(link(ok, ok).record, at: start.addingTimeInterval(61), url: url)
    let recovered = try String(contentsOf: url, encoding: .utf8)
    precondition(recovered.split(separator: "\n").count == 3)
    let file = try FileHandle(forWritingTo: url)
    try file.truncate(atOffset: 8 * 1024 * 1024)
    try file.close()
    log.record(split.record, at: start.addingTimeInterval(62), url: url)
    let rotated = try String(contentsOf: url, encoding: .utf8)
    precondition(rotated.contains(split.record))
    try FileManager.default.removeItem(at: url.appendingPathExtension("1"))
    try FileManager.default.removeItem(at: url)
    print("PASS: IPv4 and IPv6 outages, fallback, recovery, rotation, connection states, route and session gates, retry backoff, Auto-Join fallback, local relay discovery and log")
}
