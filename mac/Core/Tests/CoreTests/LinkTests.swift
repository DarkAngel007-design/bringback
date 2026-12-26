import NIOCore
import NIOPosix
import Testing
@testable import Core

@Suite(.timeLimit(.minutes(1))) struct LinkTests {
    private let mac: DeviceIdentity
    private let phone: DeviceIdentity

    private let sayYes: RequestHandler = { _ in LinkReply(status: 200) }

    init() throws {
        mac = try .generate()
        phone = try .generate()
    }

    @Test func pairedDevicesConnect() async throws {
        let server = LinkServer(identity: mac) { [phone] in $0 == phone.fingerprint }
        let port = try await server.start()
        let response = try await LinkClient(identity: phone)
            .get("/v1/hello", host: "127.0.0.1", port: port, expecting: mac.fingerprint)
        #expect(response == LinkResponse(status: 200, body: #"{"v":1}"#))
        try await server.stop()
    }

    @Test func otherPathsAreNotFound() async throws {
        let server = LinkServer(identity: mac) { [phone] in $0 == phone.fingerprint }
        let port = try await server.start()
        let response = try await LinkClient(identity: phone)
            .get("/v1/other", host: "127.0.0.1", port: port, expecting: mac.fingerprint)
        #expect(response.status == 404)
        try await server.stop()
    }

    @Test func serverRefusesAnUnknownDevice() async throws {
        let server = LinkServer(identity: mac) { _ in false }
        let port = try await server.start()
        await #expect(throws: (any Error).self) {
            try await LinkClient(identity: phone)
                .get("/v1/hello", host: "127.0.0.1", port: port, expecting: mac.fingerprint)
        }
        try await server.stop()
    }

    @Test func clientRefusesAnImpostor() async throws {
        let server = LinkServer(identity: mac) { _ in true }
        let port = try await server.start()
        await #expect(throws: (any Error).self) {
            try await LinkClient(identity: phone)
                .get("/v1/hello", host: "127.0.0.1", port: port, expecting: phone.fingerprint)
        }
        try await server.stop()
    }

    @Test func silentConnectionIsClosed() async throws {
        let limits = LinkServer.Limits(request: .milliseconds(200))
        let server = LinkServer(
            identity: mac, limits: limits, log: { _ in }, isTrusted: { _ in true }, handler: sayYes
        )
        let port = try await server.start()
        let channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .connect(host: "127.0.0.1", port: port).get()
        // Finishes only when the server hangs up. The suite's time limit fails the test otherwise.
        try await channel.closeFuture.get()
        try await server.stop()
    }

    @Test func startingTwiceIsAnError() async throws {
        let server = LinkServer(identity: mac) { _ in false }
        _ = try await server.start()
        await #expect(throws: LinkError.alreadyRunning) { try await server.start() }
        try await server.stop()
    }
}
