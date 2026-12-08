import Foundation
import Security

/// Random bytes from `SecRandomCopyBytes`, with its status checked (P357).
/// It fails closed: if the system can't supply random bytes, it throws and
/// returns nothing, so no nonce, signature or key is ever made from an
/// unfilled (all-zero) buffer.
nonisolated enum SecureRandom {
    /// Fills the buffer and returns the `OSStatus`. Production code always
    /// uses `system`; tests pass a failing or fixed source.
    typealias Source = @Sendable (inout [UInt8]) -> OSStatus

    static let system: Source = { bytes in
        let count = bytes.count
        return SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
    }

    /// `count` random bytes, or `NostrKeyError.randomGenerationFailed`.
    static func bytes(_ count: Int, using source: Source = system) throws -> Data {
        var buffer = [UInt8](repeating: 0, count: count)
        guard source(&buffer) == errSecSuccess else { throw NostrKeyError.randomGenerationFailed }
        return Data(buffer)
    }
}
