import Foundation
import CryptoKit

// Prints the public release key, or signs the archive given as an argument.
// This key is separate from the certificate macOS uses for Accessibility.
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: URL(fileURLWithPath: ".signing/update.key")))
if CommandLine.arguments.count == 1 {
    print(key.publicKey.rawRepresentation.base64EncodedString())
} else {
    let archive = URL(fileURLWithPath: CommandLine.arguments[1])
    try key.signature(for: Data(contentsOf: archive)).write(to: archive.appendingPathExtension("sig"))
}
