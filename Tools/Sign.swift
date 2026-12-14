import CryptoKit
import Foundation

// Only invoked by the maintainer, never by the menu or installer.
let dir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/CommuteRelease")
let keyFile = dir.appendingPathComponent("update.key")
let publicFile = URL(fileURLWithPath: "Resources/update.pub")
let args = CommandLine.arguments
if args.count == 2 && args[1] == "generate" {
    guard !FileManager.default.fileExists(atPath: publicFile.path) else {
        fatalError("Refusing to replace the pinned public key")
    }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    let privateKey = Curve25519.Signing.PrivateKey()
    umask(0o077)
    try privateKey.rawRepresentation.write(to: keyFile, options: .withoutOverwriting)
    umask(0o022)
    try privateKey.publicKey.rawRepresentation.write(to: publicFile, options: .withoutOverwriting)
    print("Created a local update key and public verification key")
} else if args.count == 3 {
    let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
    let message = Data("Commute \(args[1])\n".utf8) + data
    let secret = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: keyFile))
    let expected = try Curve25519.Signing.PublicKey(rawRepresentation: Data(contentsOf: publicFile))
    let signature = try secret.signature(for: message)
    guard expected.isValidSignature(signature, for: message) else { fatalError("Wrong update signing key") }
    try signature.write(to: URL(fileURLWithPath: args[2] + ".sig"), options: .atomic)
} else {
    fatalError("Usage: sign generate | sign VERSION PACKAGE")
}
