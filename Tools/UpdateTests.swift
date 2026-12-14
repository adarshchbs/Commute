import Foundation
import CryptoKit

func testUpdates() throws {
    func fixture(_ version: String, draft: Bool = false) -> Release {
        let file = "Commute-\(version)-arm64.pkg"
        return Release(tag_name: "v" + version, draft: draft, assets: [.init(name: file), .init(name: file + ".sig")])
    }
    let newer = fixture("0.10.0")
    let tests = [fixture("0.9.0"), newer, fixture("1.0.0", draft: true), fixture("../../"),
                 Release(tag_name: "v4.0.0", draft: false, assets: [])]
    precondition(Release.next(in: tests, current: "0.8.0")?.version == "0.10.0")
    precondition(Release.next(in: tests, current: "0.10.0") == nil)
    precondition(Release.next(in: tests, current: "1.0.0") == nil)
    precondition(Release.parts("0.1.0/../") == nil)
    let key = Curve25519.Signing.PrivateKey()
    let package = Data("xar!synthetic".utf8)
    let sig = try key.signature(for: Data("Commute 0.10.0\n".utf8) + package)
    try newer.verify(package, signature: sig, key: key.publicKey.rawRepresentation)
    for (release, payload) in [(newer, package + Data([0])), (fixture("1.0.0"), package)] {
        do {
            try release.verify(payload, signature: sig, key: key.publicKey.rawRepresentation)
            fatalError("Invalid update accepted")
        } catch let error as URLError where error.code == .cannotDecodeContentData {}
    }
    print("PASS: version ordering, drafts, unsigned releases, corrupted packages, replayed versions")
}

func verifyPackage(_ path: String, version: String) throws {
    let pkg = try Data(contentsOf: URL(fileURLWithPath: path))
    let signature = try Data(contentsOf: URL(fileURLWithPath: path + ".sig"))
    let key = try Data(contentsOf: URL(fileURLWithPath: "Resources/update.pub"))
    let release = Release(tag_name: "v" + version, draft: false, assets: [])
    try release.verify(pkg, signature: signature, key: key)
    print("PASS: package signed with the pinned update key")
}
