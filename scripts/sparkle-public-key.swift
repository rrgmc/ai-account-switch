// Prints the public key of the private Sparkle key on the standard input, both in base64.
// The private key is a 32-byte seed, as `generate_keys -x` writes it.
import CryptoKit
import Foundation

guard let line = readLine(), let seed = Data(base64Encoded: line.trimmingCharacters(in: .whitespaces)),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed)
else {
    FileHandle.standardError.write(Data("sparkle-public-key.swift: this is not a private Sparkle key\n".utf8))
    exit(1)
}
print(key.publicKey.rawRepresentation.base64EncodedString())
