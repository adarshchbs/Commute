import Foundation
@main struct Tests {
    static func main() throws {
        try testUpdates()
        if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "--package" {
            try verifyPackage(CommandLine.arguments[2], version: CommandLine.arguments[3])
        }
        let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let url = dir.appendingPathComponent("limits")
        precondition(FileManager.default.createFile(atPath: url.path, contents: Limits().record,
                                                    attributes: [.posixPermissions: 0o600]))
        precondition(String(decoding: Limits().record, as: UTF8.self) == "1 120 50 35\n")
        let paused = Limits(enabled: false, minutes: 5, reserve: 90, temperature: 30)
        try paused.write(to: url.path)
        let saved = try Data(contentsOf: url)
        precondition(String(decoding: saved, as: UTF8.self) == "0 005 90 30\n")
        do {
            try Limits(minutes: 241).write(to: url.path)
            fatalError("invalid duration accepted")
        } catch SettingsError.invalid { }
        let after = try Data(contentsOf: url)
        precondition(after == saved)
        for minutes in stride(from: 5, through: 240, by: 5) {
            let settings = Limits(minutes: minutes)
            try settings.write(to: url.path)
            let bytes = try Data(contentsOf: url)
            precondition(bytes.count == 12 && bytes == settings.record)
        }
        precondition(Limits(minutes: 125).durationLabel == "2 hr 5 min")
        precondition(Limits(minutes: 235).durationLabel == "3 hr 55 min")
        precondition(Limits(minutes: 240).durationLabel == "4 hr")
        for value in [29, 91] {
            do {
                try Limits(reserve: value).write(to: url.path)
                fatalError("out-of-range reserve accepted")
            } catch SettingsError.invalid { }
        }
        for value in stride(from: 30, through: 90, by: 5) {
            let settings = Limits(reserve: value)
            try settings.write(to: url.path)
            let record = try Data(contentsOf: url)
            precondition(record == settings.record)
        }
        try FileManager.default.removeItem(at: dir)
        // Synthetic data for the session history parser.
        let log = """
        2025-01-01 08:00:00 +0000 Closed session started | charge 80%
        2025-01-01 08:02:00 +0000 Closed session running | charge 80%
        2025-01-01 08:02:30 +0000 Lid open | charge 80%
        2025-01-01 08:02:30 +0000 Restored normal sleep
        """
        let session = Session.latest(in: log)
        precondition(session?.duration == 150 && session?.reason == "Lid open")
        let ongoing = log + "\n2025-01-01 08:03:00 +0000 Closed session started | charge 79%"
        precondition(Session.latest(in: ongoing)?.duration == 150)
        precondition(Session.latest(in: "") == nil)
        print("PASS: record format, pause, invalid limit, session history")
        if CommandLine.arguments.contains("--live") {
            let state = try Snapshot.read()
            precondition(state.valid)
            print("Live status:",state.title,state.limits,state.battery,state.heat)
            if let session = try Session.readLog() { print(session.summary) }
        }
    }
}
