import XCTest
import P256K
@testable import NostrCore

/// P357: every random draw in NostrCore checks the SecRandomCopyBytes status
/// and fails closed. A failing source must throw and produce nothing; a
/// working source must leave the NIP-44 payload and the BIP-340 signature
/// formats exactly as before.
final class SecureRandomTests: XCTestCase {
    /// A source that reports failure (errSecAllocate) without touching the buffer.
    static let failing: SecureRandom.Source = { _ in errSecAllocate }

    /// A source that fills with a fixed byte and reports success.
    static func fixed(_ byte: UInt8) -> SecureRandom.Source {
        { bytes in
            for i in bytes.indices { bytes[i] = byte }
            return errSecSuccess
        }
    }

    let conv = Data(repeating: 0x11, count: 32)
    let secret = Data(repeating: 0x01, count: 32)
    let message = Data(repeating: 0x42, count: 32)

    // MARK: - SecureRandom

    func testFailingSourceThrows() {
        XCTAssertThrowsError(try SecureRandom.bytes(32, using: Self.failing)) {
            XCTAssertEqual($0 as? NostrKeyError, .randomGenerationFailed)
        }
    }

    func testSystemSourceGivesFreshBytes() throws {
        let a = try SecureRandom.bytes(32), b = try SecureRandom.bytes(32)
        XCTAssertEqual(a.count, 32)
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, Data(repeating: 0, count: 32))
    }

    // MARK: - NIP-44 nonce

    func testNip44FailingNonceSourceThrowsAndEncryptsNothing() {
        final class Calls: @unchecked Sendable { var counts: [Int] = [] }
        let calls = Calls()
        let source: SecureRandom.Source = { bytes in
            calls.counts.append(bytes.count)
            return errSecAllocate
        }
        XCTAssertThrowsError(try NIP44.encrypt("thankful", conversationKey: conv, nonce: nil, randomSource: source)) {
            XCTAssertEqual($0 as? NIP44.Failure, .randomGenerationFailed)
        }
        XCTAssertEqual(calls.counts, [32], "one 32-byte nonce draw, no retry with a zero nonce")
    }

    /// The drawn nonce is what goes into the payload, in the same v2 layout:
    /// version(1) || nonce(32) || ciphertext || mac(32), identical to passing
    /// that nonce explicitly (the path the official vectors check).
    func testNip44UsesTheDrawnNonceInTheSameLayout() throws {
        let payload = try NIP44.encrypt("thankful", conversationKey: conv, nonce: nil, randomSource: Self.fixed(0xAB))
        let explicit = try NIP44.encrypt("thankful", conversationKey: conv, nonce: Data(repeating: 0xAB, count: 32))
        XCTAssertEqual(payload, explicit)
        let raw = try XCTUnwrap(Data(base64Encoded: payload))
        XCTAssertEqual(raw[0], 0x02)
        XCTAssertEqual(raw.subdata(in: 1..<33), Data(repeating: 0xAB, count: 32))
        XCTAssertEqual(raw.count, 1 + 32 + (2 + 32) + 32)
        XCTAssertEqual(try NIP44.decrypt(payload, conversationKey: conv), "thankful")
    }

    func testNip44ProductionPathStillRoundTrips() throws {
        let a = try NIP44.encrypt("thankful", conversationKey: conv)
        let b = try NIP44.encrypt("thankful", conversationKey: conv)
        XCTAssertNotEqual(a, b, "fresh nonce each time")
        XCTAssertEqual(try NIP44.decrypt(a, conversationKey: conv), "thankful")
        XCTAssertEqual(try NIP44.decryptFromSelf(try NIP44.encryptToSelf("mine", privateKey: secret), privateKey: secret), "mine")
    }

    // MARK: - Schnorr aux randomness

    func testSchnorrSignFailingSourceThrows() {
        XCTAssertThrowsError(try Schnorr.sign(messageId32: message, privkey32: secret, randomSource: Self.failing)) {
            XCTAssertEqual($0 as? NostrKeyError, .randomGenerationFailed)
        }
    }

    /// The aux bytes go to swift-secp256k1 exactly as before: the signature
    /// equals one made directly with the same aux, and it verifies.
    func testSchnorrSignUsesTheDrawnAuxUnchanged() throws {
        let sig = try Schnorr.sign(messageId32: message, privkey32: secret, randomSource: Self.fixed(0x07))
        XCTAssertEqual(sig.count, 64)
        let priv = try P256K.Schnorr.PrivateKey(dataRepresentation: secret)
        var msg = [UInt8](message)
        var aux = [UInt8](repeating: 0x07, count: 32)
        let direct = try aux.withUnsafeMutableBytes { try priv.signature(message: &msg, auxiliaryRand: $0.baseAddress) }
        XCTAssertEqual(sig, direct.dataRepresentation)
        XCTAssertTrue(Schnorr.verify(sig64: sig, messageId32: message, xonlyPubkey32: try NostrKeys.publicKey(for: secret)))
        let other = try Schnorr.sign(messageId32: message, privkey32: secret, randomSource: Self.fixed(0x08))
        XCTAssertNotEqual(sig, other, "aux reaches the signer")
    }

    func testSignedEventStillVerifies() throws {
        let event = try UnsignedEvent(kind: 1, tags: [], content: "hi").signed(privateKey: secret, createdAt: 1)
        XCTAssertTrue(event.isValid)
    }

    // MARK: - Schnorr.randomPrivkey

    func testRandomPrivkeyFailingSourceThrows() {
        XCTAssertThrowsError(try Schnorr.randomPrivkey(randomSource: Self.failing)) {
            XCTAssertEqual($0 as? NostrKeyError, .randomGenerationFailed)
        }
    }

    func testRandomPrivkeyReturnsTheDrawnBytes() throws {
        XCTAssertEqual(try Schnorr.randomPrivkey(randomSource: Self.fixed(0x05)), Data(repeating: 0x05, count: 32))
        XCTAssertEqual(try Schnorr.randomPrivkey().count, 32)
    }
}
