import CoreGraphics
import Foundation
import Testing
@testable import Core

@Suite struct SnipTests {
    private func example(_ path: String) throws -> Data {
        let folder = URL(filePath: #filePath).appending(path: "../../../../../protocol/examples").standardized
        return try Data(contentsOf: folder.appending(path: path))
    }

    private func message(_ body: [String: Any]) throws -> SnipRequest? {
        SnipRequest(json: try JSONSerialization.data(withJSONObject: [
            "v": 1, "type": "snip.take", "id": "msg_test1", "body": body
        ]))
    }

    @Test func understandsTheSharedExamples() throws {
        let area = CGRect(x: 0.25, y: 0.1, width: 0.5, height: 0.4)
        #expect(SnipRequest(json: try example("valid/snip.take.json")) == SnipRequest(display: 1, area: area))
        #expect(SnipRequest(json: try example("invalid/snip.take.json")) == nil)
        #expect(try message(["display": 0]) == SnipRequest(display: 0))
    }

    @Test func refusesWhatDoesNotBelong() throws {
        let area: [String: Any] = ["x": 0.5, "y": 0.5, "width": 0.2, "height": 0.2]
        #expect(try message(["display": 0, "area": area]) != nil)
        #expect(try message(["area": area]) == nil && message(["display": 16]) == nil)
        #expect(try message(["display": true]) == nil && message(["display": 0.5]) == nil)
        for (key, value) in [("x", -0.1), ("y", 1.1), ("width", 0), ("height", true), ("x", "0"), ("depth", 1)]
            as [(String, Any)] {
            #expect(try message(["display": 0, "area": area.merging([key: value]) { $1 }]) == nil, "\(key) \(value)")
        }
    }

    /// A finger does not stop exactly at the edge.
    @Test func nothingLiesBeyondTheEdge() throws {
        let over = try message(["display": 0, "area": ["x": 0.75, "y": 0.5, "width": 0.5, "height": 1]])
        #expect(over?.area == CGRect(x: 0.75, y: 0.5, width: 0.25, height: 0.5))
        #expect(try message(["display": 0, "area": ["x": 1, "y": 0.5, "width": 0.5, "height": 1]]) == nil)
    }

    /// Only an open control may have a picture, and the remote's own key is not enough.
    @Test func withoutAnOpenControlThereIsNoPicture() async throws {
        let taken = Locked(0)
        let control = RemoteGate(store: MemoryStore(), purpose: .control, hooks: .init(
            ask: { true }, act: { _ in RemoteStatus(volume: nil, isAwake: false) }, openUntil: { _ in }
        ))
        let desk = PictureDesk(control: control, snip: { _ in
            taken.with { $0 += 1 }
            return true
        })
        let (mac, phone) = (try DeviceIdentity.generate(), try DeviceIdentity.generate())
        let server = LinkServer(identity: mac, pictures: desk, isTrusted: { _ in true })
        let port = try await server.start()
        for token in [nil, String(repeating: "0", count: 64)] {
            var request = OutgoingRequest(method: .POST, path: "/v1/snip", host: "127.0.0.1", patience: .seconds(5))
            request.body = .data(try example("valid/snip.take.json"))
            if let token { request.headers.add(name: "Control-Token", value: token) }
            let reply = try await LinkClient(identity: phone).send(request, port: port, expecting: mac.fingerprint)
            #expect(reply.status == 403)
        }
        #expect(taken.with { $0 } == 0)
        try await server.stop()
    }
}
