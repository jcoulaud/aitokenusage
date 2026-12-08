// Prints the Sparkle public key (SUPublicEDKey) of a private key file made by
// generate_keys -x: the base64 of a 32-byte Ed25519 seed.
import CryptoKit
import Foundation

guard CommandLine.arguments.count == 2,
    let text = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8),
    let seed = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
    let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed)
else {
    FileHandle.standardError.write(Data("usage: swift sparkle-public-key.swift <generate_keys -x file>\n".utf8))
    exit(1)
}
print(key.publicKey.rawRepresentation.base64EncodedString())
