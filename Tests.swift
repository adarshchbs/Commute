import Foundation
@main struct Tests {
    static func main() throws {
        try testUpdates()
        try testConnection()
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
        for value in 30...40 {
            try Limits(temperature: value).write(to: url.path)
            let bytes = try Data(contentsOf: url)
            precondition(String(decoding: bytes, as: UTF8.self) == "1 120 50 \(value)\n")
        }
        for value in [29, 41] {
            do {
                try Limits(temperature: value).write(to: url.path)
                fatalError("out-of-range temperature accepted")
            } catch SettingsError.invalid { }
            let bytes = try Data(contentsOf: url)
            precondition(bytes == Limits(temperature: 40).record)
        }
        for (extra, maximum) in [("", 35), (#","maxTemperature":40"#, 40), (#","maxTemperature":42"#, 40)] {
            let json = """
            {"battery":80,"heat":32,"thermal":0,"low":true,"reason":"ready","enabled":true,
             "valid":true,"minutes":120,"reserve":50,"temperature":35\(extra)}
            """
            let status = try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
            precondition(status.temperatureRange == 30...maximum)
        }
        do {
            try Cooling.request(.six, path: url.path)
            fatalError("accepted a regular file as a fan command pipe")
        } catch SettingsError.invalid { }
        let fifo = dir.appendingPathComponent("precool").path
        precondition(mkfifo(fifo, 0o600) == 0)
        do {
            try Cooling.request(.three, path: fifo)
            fatalError("accepted a request with no helper")
        } catch SettingsError.helper { }
        let reader = open(fifo, O_RDONLY | O_NONBLOCK)
        precondition(reader >= 0)
        let commands: [(Cooling.Duration?, UInt8)] = [(.three, 49), (.six, 54), (nil, 48)]
        for (duration, expected) in commands {
            try Cooling.request(duration, path: fifo)
            var byte: UInt8 = 0
            precondition(read(reader, &byte, 1) == 1 && byte == expected)
        }
        close(reader)
        let sessionCooling = Cooling(state: "session", rpm: 5240)
        precondition(!sessionCooling.active && sessionCooling.detail.contains("5240 rpm"))
        let oldHelper = Cooling(state: "ready")
        precondition(oldHelper.duration(for: .six) == .three)
        let ready = Cooling(state: "ready", maxSeconds: 360)
        precondition(ready.duration(for: .three) == .three && ready.duration(for: .six) == .six)
        let active = try JSONDecoder().decode(Cooling.self, from:
            Data(#"{"state":"active","startHeat":36.5,"seconds":89,"rpm":5300}"#.utf8))
        precondition(active.active && active.detail.contains("1:29"))
        precondition(Cooling(state: "active", startHeat: 32, seconds: 360, rpm: 5200).detail.contains("6:00"))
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
