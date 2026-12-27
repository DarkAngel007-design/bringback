import AppModel
@testable import Core
import CoreGraphics
import Foundation
import Observation
import Security
import Testing
import Vision

/// A store that can be locked and unlocked, like the Keychain.
private final class TestStore: SecretStore, @unchecked Sendable {
    private let memory = MemoryStore()
    private let lock = NSLock()
    private var readable = true
    private var writable = true

    func allow(reading: Bool, writing: Bool) { lock.withLock { (readable, writable) = (reading, writing) } }

    func read(_ name: String) throws -> Data? {
        guard lock.withLock({ readable }) else { throw KeychainError(status: errSecInteractionNotAllowed) }
        return memory.read(name)
    }

    func write(_ name: String, _ value: Data) throws {
        guard lock.withLock({ writable }) else { throw KeychainError(status: errSecInteractionNotAllowed) }
        memory.write(name, value)
    }

    func remove(_ name: String) { memory.remove(name) }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct PairingModelTests {
    private let store = TestStore()

    private func model(hosts: [String] = ["127.0.0.1"], lifetime: TimeInterval = 60) -> PairingModel {
        PairingModel(store: store, hosts: hosts, bindTo: "127.0.0.1", lifetime: lifetime)
    }

    private func savedPhone(_ name: String = "Old phone") throws -> PairedPhone {
        let phone = PairedPhone(fingerprint: try DeviceIdentity.generate().fingerprint, name: name)
        try PairedPhones(store: store).add(phone)
        return phone
    }

    /// Waits for a screen that something else causes, such as a deadline.
    private func wait(_ model: PairingModel, until isRight: (PairingModel.Screen) -> Bool) async throws {
        while !isRight(model.screen) { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func startsWithNoPhone() async {
        let model = model()
        #expect(model.screen == .loading)
        await model.load()
        #expect(model.screen == .notPaired)
    }

    @Test func remembersThePhone() async throws {
        let phone = try savedPhone()
        let model = model()
        await model.load()
        #expect(model.screen == .paired(phone))
    }

    @Test func showsACodeAndCancels() async {
        let model = model()
        await model.load()
        await model.showCode()
        guard case .scan = model.screen else { return #expect(Bool(false), "expected a QR code") }
        await model.cancel()
        #expect(model.screen == .notPaired)
    }

    @Test func pairingAnotherPhoneKeepsTheFirst() async throws {
        let first = try savedPhone()
        let model = model()
        await model.load()
        await model.showCode()
        _ = try await scan(model, with: .generate(), name: "Pixel 8")
        try await wait(model) { if case .compare = $0 { true } else { false } }
        await model.confirm()
        try await wait(model) { if case .paired = $0 { true } else { false } }
        #expect(model.saved.map(\.name) == ["Pixel 8", first.name] && model.phone?.name == "Pixel 8")
        #expect(model.inUse() == model.phone?.fingerprint)

        model.use(first.fingerprint)
        #expect(model.phone == first && model.screen == .paired(first) && model.inUse() == first.fingerprint)
        var left: [Fingerprint] = []
        model.onUnpaired = { left.append($0) }
        model.unpair(first)
        #expect(model.phone?.name == "Pixel 8" && left == [first.fingerprint] && !model.trust(first.fingerprint))
        // The one that waits can leave as well.
        model.phoneLeft(model.saved[0].fingerprint)
        #expect(model.saved.isEmpty && model.screen == .notPaired && model.lastLeft == "Pixel 8")
    }

    @Test func cancellingANewCodeKeepsTheOldPhone() async throws {
        let phone = try savedPhone()
        let model = model()
        await model.load()
        await model.showCode()
        await model.cancel()
        #expect(model.screen == .paired(phone))
    }

    /// Scans the code the panel shows, as a phone would.
    private func scan(_ model: PairingModel, with phone: DeviceIdentity, name: String) async throws -> LinkResponse {
        guard case .scan(let content, _) = model.screen else { throw PairingError.nothingToConfirm }
        let offer = try JSONDecoder().decode(PairingOffer.self, from: content)
        let body = try JSONSerialization.data(withJSONObject: ["v": 1, "secret": offer.secret, "name": name])
        let request = OutgoingRequest(method: .POST, path: "/v1/pair", host: "127.0.0.1", body: .data(body))
        return try await LinkClient(identity: phone).send(request, port: offer.port, expecting: offer.key)
    }

    @Test func pairsAPhoneFromStartToFinish() async throws {
        let model = model()
        await model.load()
        await model.showCode()
        let phone = try DeviceIdentity.generate()
        #expect(try await scan(model, with: phone, name: "Pixel 8").status == 200)
        try await wait(model) { if case .compare = $0 { true } else { false } }
        guard case .compare(let name, let code, _) = model.screen else { return }
        #expect(name == "Pixel 8")
        #expect(code.count == 6)
        await model.confirm()
        try await wait(model) { if case .paired = $0 { true } else { false } }
        #expect(try PairedPhones(store: store).current?.fingerprint == phone.fingerprint)
    }

    @Test func theAnswerAboutAnywhereCountsOnceAPhoneIsPaired() async throws {
        let model = model()
        var answers: [Bool] = []
        model.onPaired = { answers.append($0) }
        await model.load()
        for answer in [false, true] {
            await model.showCode()
            // It is asked anew each time, with yes chosen.
            #expect(model.isAllowedFromAnywhere)
            _ = try await scan(model, with: .generate(), name: "Pixel 8")
            try await wait(model) { if case .compare = $0 { true } else { false } }
            model.isAllowedFromAnywhere = answer
            await model.confirm()
            try await wait(model) { if case .paired = $0 { true } else { false } }
        }
        await model.showCode()
        await model.cancel()
        #expect(answers == [false, true])
    }

    /// Sending and receiving start and stop because of this, so a missed change means neither works.
    @Test func everyChangeOfPhoneCanBeNoticed() async throws {
        let model = model()
        await model.load()
        func noticed(_ change: () async throws -> Void) async throws -> Bool {
            let (changes, note) = AsyncStream<Void>.makeStream()
            withObservationTracking { _ = model.pair?.phone } onChange: { note.yield() }
            try await change()
            note.finish()
            for await _ in changes { return true }
            return false
        }
        #expect(try await noticed {
            await model.showCode()
            _ = try await scan(model, with: .generate(), name: "Pixel 8")
            try await wait(model) { if case .compare = $0 { true } else { false } }
            await model.confirm()
            try await wait(model) { if case .paired = $0 { true } else { false } }
        })
        #expect(model.pair?.phone.name == "Pixel 8")
        #expect(try await noticed { model.unpair(model.saved[0]) })
        #expect(model.pair == nil)
    }

    @Test func phoneThatCannotBeSavedIsReported() async throws {
        let model = model()
        await model.load()
        await model.showCode()
        _ = try await scan(model, with: .generate(), name: "Pixel 8")
        try await wait(model) { if case .compare = $0 { true } else { false } }
        store.allow(reading: true, writing: false)
        await model.confirm()
        try await wait(model) { if case .notice = $0 { true } else { false } }
        await model.dismiss()
        #expect(model.screen == .notPaired)
    }

    @Test func expiredCodeSaysSo() async throws {
        let model = model(lifetime: 0.05)
        await model.load()
        await model.showCode()
        try await wait(model) { if case .notice = $0 { true } else { false } }
        await model.dismiss()
        #expect(model.screen == .notPaired)
    }

    @Test func anOldCodeCannotDisturbANewOne() async throws {
        let model = model(lifetime: 1.5)
        await model.load()
        await model.showCode()
        try await Task.sleep(for: .milliseconds(1000))
        await model.showCode()
        // The first code would have expired by now. The second has not.
        try await Task.sleep(for: .milliseconds(700))
        guard case .scan = model.screen else { return #expect(Bool(false), "expected the new QR code") }
    }

    @Test func noNetworkSaysSo() async {
        let model = model(hosts: [])
        await model.load()
        await model.showCode()
        guard case .notice(let notice) = model.screen else { return #expect(Bool(false), "expected a notice") }
        #expect(notice.title.contains("network"))
    }

    @Test func lockedKeychainSaysSoAndCanBeRetried() async {
        store.allow(reading: false, writing: false)
        let model = model()
        await model.load()
        guard case .notice = model.screen else { return #expect(Bool(false), "expected a notice") }
        store.allow(reading: true, writing: true)
        await model.dismiss()
        #expect(model.screen == .notPaired)
    }

    @Test func unpairsOnlyAfterAsking() async throws {
        let phone = try savedPhone()
        let model = model()
        await model.load()
        model.askToUnpair(model.saved[0])
        #expect(model.screen == .confirmUnpair(phone))
        model.unpair(model.saved[0])
        #expect(model.screen == .notPaired)
        #expect(try PairedPhones(store: store).current == nil)
    }

    @Test func failedUnpairSaysThePhoneIsStillPaired() async throws {
        let phone = try savedPhone()
        let model = model()
        await model.load()
        store.allow(reading: true, writing: false)
        model.unpair(model.saved[0])
        guard case .notice = model.screen else { return #expect(Bool(false), "expected a notice") }
        await model.dismiss()
        #expect(model.screen == .paired(phone))
    }

    @Test func qrCodeCanBeRead() async throws {
        let model = model()
        await model.load()
        await model.showCode()
        guard case .scan(let content, _) = model.screen else { return #expect(Bool(false), "expected a QR code") }
        let small = try #require(QRCode.image(for: content))
        let image = try #require(enlarge(small, by: 6))
        let request = VNDetectBarcodesRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        #expect(request.results?.first?.payloadStringValue == String(data: content, encoding: .utf8))
        await model.cancel()
    }

    private func enlarge(_ image: CGImage, by scale: Int) -> CGImage? {
        let context = CGContext(
            data: nil, width: image.width * scale, height: image.height * scale, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
        context?.interpolationQuality = .none
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width * scale, height: image.height * scale))
        return context?.makeImage()
    }
}
