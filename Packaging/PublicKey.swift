import CryptoKit
import Foundation
// The public half of the update key read from standard input.
let seed = Data(base64Encoded: readLine() ?? "")!
print(try Curve25519.Signing.PrivateKey(rawRepresentation: seed).publicKey.rawRepresentation.base64EncodedString())
