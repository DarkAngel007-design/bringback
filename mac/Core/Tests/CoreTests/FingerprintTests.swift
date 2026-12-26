import Testing
@testable import Core

@Suite struct FingerprintTests {
    @Test func survivesBeingWrittenAndRead() throws {
        let fingerprint = try DeviceIdentity.generate().fingerprint
        #expect(Fingerprint(hex: fingerprint.description) == fingerprint)
    }

    @Test func isTheStandardSHA256() {
        // SHA-256 of "abc", from the published test vectors.
        let expected = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        #expect(Fingerprint(publicKey: Array("abc".utf8)).description == expected)
    }

    @Test(arguments: ["", "ab", String(repeating: "g", count: 64), String(repeating: "A", count: 64),
                      String(repeating: "a", count: 63), String(repeating: "a", count: 65)])
    func refusesBadText(hex: String) {
        #expect(Fingerprint(hex: hex) == nil)
    }

    @Test func everyDeviceIsDifferent() throws {
        #expect(try DeviceIdentity.generate().fingerprint != DeviceIdentity.generate().fingerprint)
    }
}
