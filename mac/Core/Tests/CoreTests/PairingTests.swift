import Foundation
import Testing
@testable import Core

private let examples = URL(filePath: #filePath)
    .deletingLastPathComponent().appending(path: "../../../../protocol/examples").standardized

@Suite(.timeLimit(.minutes(1))) struct PairingTests {
    private struct CodeExample: Decodable {
        let macKey: Fingerprint
        let phoneKey: Fingerprint
        let secret: String
        let code: String
    }

    @Test func codesMatchTheSharedExamples() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let data = try Data(contentsOf: examples.appending(path: "pairing-codes.json"))
        let rows = try decoder.decode([CodeExample].self, from: data)
        #expect(rows.count == 3)
        for row in rows {
            let secret = try #require(PairingSecret(hex: row.secret))
            #expect(secret.code(mac: row.macKey, phone: row.phoneKey) == row.code)
        }
    }

    @Test func requestAgreesWithTheSharedExamples() throws {
        let valid = try Data(contentsOf: examples.appending(path: "valid/pair.request.json"))
        let invalid = try Data(contentsOf: examples.appending(path: "invalid/pair.request.json"))
        #expect(PairRequest(json: valid)?.name == "Pixel 8")
        #expect(PairRequest(json: invalid) == nil)
    }

    @Test(arguments: [
        #"{"v":2,"secret":"S","name":"Pixel"}"#,
        #"{"v":true,"secret":"S","name":"Pixel"}"#,
        #"{"v":1,"secret":"S","name":"Pixel","extra":1}"#,
        #"{"v":1,"secret":"1234","name":"Pixel"}"#,
        #"{"v":1,"secret":"S","name":" "}"#,
        #"{"v":1,"secret":"S","name":"a\nb"}"#,
        #"{"v":1,"secret":"S","name":"a\u202eb"}"#,
        "[]", "", "nonsense"
    ])
    func badRequestIsRefused(json: String) {
        let text = json.replacingOccurrences(of: "\"S\"", with: "\"\(String(repeating: "0", count: 32))\"")
        #expect(PairRequest(json: Data(text.utf8)) == nil)
    }

    @Test func everySecretIsDifferent() {
        #expect(PairingSecret().hex != PairingSecret().hex)
        #expect(PairingSecret().hex.count == 32)
    }

    @Test func confirmingBeforeAPhoneScansIsAnError() async throws {
        let phones = try PairedPhones(store: MemoryStore())
        let session = PairingSession(identity: try .generate(), phones: phones)
        _ = try await session.open(hosts: ["127.0.0.1"], bindTo: "127.0.0.1")
        await #expect(throws: PairingError.nothingToConfirm) { try await session.confirm() }
        await session.decline()
        #expect(phones.current == nil)
    }

    @Test func noNetworkIsAClearError() async throws {
        let session = PairingSession(identity: try .generate(), phones: try PairedPhones(store: MemoryStore()))
        await #expect(throws: PairingError.noNetwork) { try await session.open(hosts: []) }
    }

    @Test func attemptEndsWhenNobodyScans() async throws {
        let phones = try PairedPhones(store: MemoryStore())
        let session = PairingSession(identity: try .generate(), phones: phones, lifetime: .milliseconds(50))
        _ = try await session.open(hosts: ["127.0.0.1"], bindTo: "127.0.0.1")
        var events: [PairingSession.Event] = []
        for await event in session.events { events.append(event) }
        #expect(events == [.ended(.expired)])
    }
}
