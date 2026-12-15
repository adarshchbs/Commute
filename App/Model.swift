import Foundation
import Darwin

struct Limits: Equatable, Sendable {
    var enabled = true
    static let minuteRange = 5...240
    var minutes = 120
    var durationLabel: String {
        if minutes < 60 { return "\(minutes) min" }
        let hours = "\(minutes / 60) hr"
        return minutes % 60 == 0 ? hours : "\(hours) \(minutes % 60) min"
    }
    static let reserveRange = 30...90
    var reserve = 50
    static let temperatureRange = 30...40
    var temperature = 35

    var record: Data {
        Data(String(format: "%d %03d %02d %02d\n", enabled ? 1 : 0, minutes, reserve, temperature).utf8)
    }

    func write(to path: String = "/Library/Application Support/local.commute-sleep/limits") throws {
        guard Self.minuteRange.contains(minutes), Self.reserveRange.contains(reserve),
              Self.temperatureRange.contains(temperature) else { throw SettingsError.invalid }
        let fd = open(path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        var state = stat()
        guard fstat(fd, &state) == 0, state.st_mode & S_IFMT == S_IFREG,
              state.st_uid == getuid(), state.st_mode & 0o077 == 0, state.st_size == 12,
              state.st_nlink == 1 else { throw SettingsError.invalid }
        let bytes = record
        let written = bytes.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) }
        guard written == bytes.count, fsync(fd) == 0 else { throw SettingsError.write }
    }
}

enum SettingsError: LocalizedError {
    case invalid, write, helper
    var errorDescription: String? {
        switch self {
        case .invalid: "Check the helper’s settings file and permissions."
        case .write: "Couldn’t save the new settings. Check the helper log."
        case .helper: "The commute helper isn’t responding."
        }
    }
}

struct Cooling: Decodable, Sendable {
    enum Duration: Int, CaseIterable, Sendable {
        case three = 3, six = 6
    }
    let state: String?
    var maxSeconds: Int?
    var supportsSix: Bool { (maxSeconds ?? 180) >= 360 }
    func duration(for choice: Duration) -> Duration { supportsSix ? choice : .three }
    var startHeat: Double?
    var seconds: Int?
    var rpm: Int?
    var active: Bool { state == "active" }

    var detail: String {
        if active, let seconds, let startHeat, let rpm {
            return String(format: "%d:%02d left · %.1f°C start · %d rpm", seconds / 60, seconds % 60, startHeat, rpm)
        }
        switch state {
        case "session": return "Automatic cooling · \(rpm ?? 0) rpm"
        case "busy": return "Fans already under manual control."
        case "blocked": return "Open the lid and check power and thermal status."
        default: return supportsSix ? "Max fans · Lid open" : "Max fans · 3 min · Lid open"
        }
    }

    static func request(_ duration: Duration?, path: String = "/Library/Application Support/local.commute-sleep/precool") throws {
        let fd = open(path, O_WRONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw SettingsError.helper }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFIFO, info.st_uid == getuid(),
              info.st_mode & 0o077 == 0, info.st_nlink == 1,
              fcntl(fd, F_SETNOSIGPIPE, 1) == 0 else { throw SettingsError.invalid }
        let command: UInt8 = switch duration {
        case .three: UInt8(ascii: "1") // Original Start command.
        case .six: UInt8(ascii: "6")
        case nil: UInt8(ascii: "0")
        }
        var byte = command
        guard Darwin.write(fd, &byte, 1) == 1 else { throw SettingsError.helper }
    }
}

struct Snapshot: Decodable, Sendable {
    let cooling: Cooling?
    let battery: Int
    let heat: Double
    let thermal: Int
    let low: Bool
    let automaticLowPower: Bool?
    let maxMinutes: Int?
    let maxTemperature: Int?
    var temperatureRange: ClosedRange<Int> {
        // Helpers that predate maxTemperature reject settings above 35°C.
        let range = Limits.temperatureRange
        return range.lowerBound...min(range.upperBound, max(range.lowerBound, maxTemperature ?? 35))
    }
    let reason: String
    let valid: Bool
    let enabled: Bool
    let minutes: Int
    let reserve: Int
    let temperature: Int
    var limits: Limits {
        Limits(enabled: enabled, minutes: minutes, reserve: reserve, temperature: temperature)
    }
    var title: String {
        switch reason {
        case "ready": "Ready for lid close"
        case "paused": "Paused"
        case "external power": "Waiting for battery power"
        case "Low Power Mode off": "Low Power Mode is off"
        case "preparing Low Power Mode": "Switching to Low Power Mode"
        case "battery reserve": "Battery reserve reached"
        case "battery temperature cutoff": "Battery too warm"
        case "thermal pressure", "serious thermal pressure", "critical thermal pressure": "Mac is cooling down"
        case "session active": "Keeping Mac awake"
        default: reason.prefix(1).uppercased() + reason.dropFirst()
        }
    }

    static func read() throws -> Snapshot {
        let status = try command("/bin/launchctl", ["print", "system/local.commute-sleep"])
        guard String(decoding: status, as: UTF8.self).contains("state = running") else {
            throw SettingsError.helper
        }
        let data = try command("/Library/PrivilegedHelperTools/local.commute-sleep", ["--json"])
        return try JSONDecoder().decode(Snapshot.self, from: data)
    }

    private static func command(_ file: String, _ args: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: file)
        process.arguments = args
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SettingsError.helper }
        return data
    }
}

let logURL = URL(fileURLWithPath: "/var/log/local.commute-sleep.log")

struct Session: Sendable {
    let end: Date
    let duration: Int
    let reason: String
    var summary: String {
        let length = duration < 60 ? "\(duration)s" : "\(duration / 60)m \(duration % 60)s"
        return "\(end.formatted(.relative(presentation: .numeric))) · \(length) · \(reason)"
    }

    static func latest(in text: String) -> Session? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        var stop: (Date, String)?
        for line in text.split(separator: "\n").reversed() {
            guard line.count > 26, line.contains(" | charge ") else { continue }
            let event = String(line.dropFirst(26).prefix(while: { $0 != "|" })).trimmingCharacters(in: .whitespaces)
            if event == "Closed session running" { continue }
            guard let date = formatter.date(from: String(line.prefix(25))) else { continue }
            if event == "Closed session started" {
                guard let (end, reason) = stop, end >= date else { continue }
                return Session(end: end, duration: Int(end.timeIntervalSince(date)), reason: reason)
            }
            if event != "Ready" { stop = (date, event) }
        }
        return nil
    }

    static func readLog() throws -> Session? {
        let file = try FileHandle(forReadingFrom: logURL)
        defer { file.closeFile() }
        let end = try file.seekToEnd()
        try file.seek(toOffset: end > 65536 ? end - 65536 : 0)
        return latest(in: String(decoding: try file.readToEnd() ?? Data(), as: UTF8.self))
    }
}
