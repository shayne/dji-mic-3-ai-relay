import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 4, let signature = Data(base64Encoded: args[2]),
    let publicKey = Data(base64Encoded: args[3])
else { fatalError("Expected an archive, signature and Sparkle public key") }
let archive = try Data(contentsOf: URL(fileURLWithPath: args[1]), options: .mappedIfSafe)
let key = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
guard key.isValidSignature(signature, for: archive) else {
    fatalError("This archive cannot be verified by the app’s Sparkle key")
}
