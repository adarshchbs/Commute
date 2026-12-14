import CryptoKit
import Foundation

struct Release: Decodable, Sendable {
    let tag_name: String
    let draft: Bool
    let assets: [Asset]
    struct Asset: Decodable, Sendable { let name: String }
    var version: String { String(tag_name.dropFirst()) }
    var filename: String { "Commute-\(version)-arm64.pkg" }
    static let feed = URL(string: "https://api.github.com/repos/adarshchbs/Commute/releases?per_page=30")!

    static func parts(_ value: String) -> [Int]? {
        let fields = value.split(separator: ".", omittingEmptySubsequences: false)
        let integers = fields.compactMap { Int($0) }
        guard fields.count == 3, integers.count == 3, integers.allSatisfy({ $0 >= 0 }),
              integers.map(String.init).joined(separator: ".") == value else { return nil }
        return integers
    }

    static func next(in releases: [Release], current: String) -> Release? {
        guard var best = parts(current) else { return nil }
        var match: Release?
        for release in releases where !release.draft && release.tag_name.hasPrefix("v") {
            let names = release.assets.map(\.name)
            guard let v = parts(release.version), best.lexicographicallyPrecedes(v),
                  names.contains(release.filename), names.contains(release.filename + ".sig") else { continue }
            best = v
            match = release
        }
        return match
    }

    // Never execute code from a release description or follow asset names from the feed.
    private static func fetch(_ url: URL, limit: Int) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Commute-Updater", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              response.url?.scheme == "https", response.expectedContentLength <= limit else {
            throw URLError(.badServerResponse)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }

    static func check(current: String) async throws -> Release? {
        let data = try await fetch(feed, limit: 2_000_000)
        return next(in: try JSONDecoder().decode([Release].self, from: data), current: current)
    }

    func verify(_ data: Data, signature: Data, key: Data) throws {
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: key)
        guard data.starts(with: "xar!".utf8),
              publicKey.isValidSignature(signature, for: Data("Commute \(version)\n".utf8) + data)
        else { throw URLError(.cannotDecodeContentData) }
    }

    func download(key: Data) async throws -> URL {
        guard Self.parts(version) != nil, tag_name == "v" + version else { throw URLError(.badURL) }
        let base = "https://github.com/adarshchbs/Commute/releases/download/\(tag_name)/\(filename)"
        let sig = try await Self.fetch(URL(string: base + ".sig")!, limit: 64)
        let data = try await Self.fetch(URL(string: base)!, limit: 32_000_000)
        try verify(data, signature: sig, key: key)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let target = folder.appendingPathComponent(filename)
        try data.write(to: target, options: .withoutOverwriting)
        return target
    }
}
