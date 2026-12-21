import Foundation
import CryptoKit

// Keep the release key separate from the certificate used by macOS for Accessibility.
let keyURL = URL(fileURLWithPath: ".signing/update.key")
let key: Curve25519.Signing.PrivateKey
if FileManager.default.fileExists(atPath: keyURL.path) {
    key = try .init(rawRepresentation: Data(contentsOf: keyURL))
} else {
    guard CommandLine.arguments.count == 1 else { fatalError("Missing release key") }
    key = .init()
    try key.rawRepresentation.write(to: keyURL, options: .withoutOverwriting)
}
if CommandLine.arguments.count == 1 {
    print(key.publicKey.rawRepresentation.base64EncodedString())
} else {
    let archive = URL(fileURLWithPath: CommandLine.arguments[1])
    try key.signature(for: Data(contentsOf: archive)).write(to: archive.appendingPathExtension("sig"))
}
