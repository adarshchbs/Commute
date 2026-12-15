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
    var sample = LinkSample(route: true, internet: true, server: true, edges: 4)
    precondition(sample.healthy)
    sample.edges = 0
    precondition(!sample.healthy && sample.detail.contains("reconnecting"))
    sample.edges = nil
    precondition(!sample.healthy && sample.detail.contains("unverified"))
    sample.internet = false
    precondition(!sample.healthy && sample.detail.contains("Internet check failed"))
    let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(UUID().uuidString)
    var log = ConnectionLog()
    let start = Date()
    for offset in [0.0, 1.0, 60.0] { log.record(sample.record, at: start.addingTimeInterval(offset), url: url) }
    let contents = try String(contentsOf: url, encoding: .utf8)
    precondition(contents.split(separator: "\n").count == 2)
    try FileManager.default.removeItem(at: url)
    print("PASS: connection states, route and session gates, retry backoff, local relay discovery and log")
}
