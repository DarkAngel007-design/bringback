import AppModel
import Core
import Foundation
import IrohLib
import Network
import os

/// Finds the phones by their keys with iroh, directly or over a relay. See decision 053.
///
/// Each connection of the phone to our server becomes one stream, and each of ours to the phone's
/// server as well. What is inside is our own TLS, so nothing here has to be trusted.
public final class IrohTunnel: Tunnel, @unchecked Sendable {
    public enum Failure: Error { case noPort }

    /// Both devices have to say the same, so another use of iroh never lands here.
    private static let name = Data("bringback/1".utf8)
    /// More than the app ever needs at once.
    private static let mostStreams: UInt64 = 32

    private struct State {
        var endpoint: Endpoint?
        var accepting: Task<Void, Never>?
        /// By the phone's key, always the newest.
        var phones: [String: Phone] = [:]
        /// Ports on this Mac that our own connections to the server come from, and for which phone.
        var sources: [Int: String] = [:]
    }

    private struct Phone {
        let connection: Connection
        /// Leads back to this phone, and to no other.
        let back: NWListener

        func close() {
            back.cancel()
            try? connection.close(errorCode: 0, reason: Data())
        }
    }

    private let lock = NSLock()
    private var state = State()
    private let queue = DispatchQueue(label: "bringback.anywhere")
    private let logger = Logger(subsystem: AppInfo.name, category: "anywhere")

    public init() {}

    private func with<Result>(_ use: (inout State) -> Result) -> Result { lock.withLock { use(&state) } }

    public func id(secret: Data) throws -> String {
        try SecretKey.fromBytes(bytes: secret).public().description
    }

    public func open(secret: Data, phones: Set<String>, server: Int) async throws {
        let endpoint = try await Endpoint.bind(
            options: EndpointOptions(preset: presetN0(), secretKey: secret, alpns: [Self.name])
        )
        let accepting = Task { [weak self] in
            while !Task.isCancelled, let incoming = await endpoint.acceptNext() {
                Task { await self?.welcome(incoming, phones: phones, server: server) }
            }
        }
        with { state in
            state.endpoint = endpoint
            state.accepting = accepting
        }
    }

    public func close() async {
        let old = with { state in
            defer { state = State() }
            return state
        }
        old.accepting?.cancel()
        old.phones.values.forEach { $0.close() }
        try? await old.endpoint?.close()
    }

    public func back(from source: Int) -> PhoneAddress? {
        with { state in
            guard let phone = state.sources[source], let port = state.phones[phone]?.back.port else { return nil }
            return PhoneAddress(host: "127.0.0.1", port: Int(port.rawValue))
        }
    }

    private func welcome(_ incoming: Incoming, phones: Set<String>, server: Int) async {
        do {
            let connection = try await incoming.accept().connect()
            let phone = connection.remoteId().description
            guard phones.contains(phone) else {
                logger.info("Refused a device that is not a saved phone")
                return try connection.close(errorCode: 1, reason: Data())
            }
            try connection.setMaxConcurrentBiStreams(count: Self.mostStreams)
            let new = Phone(connection: connection, back: try await listenForWayBack(to: connection))
            with { state in
                defer { state.phones[phone] = new }
                return state.phones[phone]
            }?.close()
            while true {
                let stream = try await connection.acceptBi()
                Task { await pass(stream, of: phone, to: server) }
            }
        } catch {
            // The phone went elsewhere. It comes back by itself.
            logger.info("The phone's connection from anywhere has ended")
        }
    }

    private func pass(_ stream: BiStream, of phone: String, to server: Int) async {
        guard let port = NWEndpoint.Port(rawValue: UInt16(server)) else { return }
        let wire = Wire(NWConnection(host: "127.0.0.1", port: port, using: .tcp), queue: queue)
        guard await wire.start() else { return }
        let source = wire.source
        // Known before the first byte, because the server asks where it came from.
        if let source { with { $0.sources[source] = phone } }
        await wire.join(stream)
        if let source { with { $0.sources[source] = nil } }
    }

    /// Whoever connects here on this Mac reaches this phone's server.
    private func listenForWayBack(to phone: Connection) async throws -> NWListener {
        let options = NWParameters.tcp
        options.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: options)
        listener.newConnectionHandler = { [queue] connection in
            Task {
                let wire = Wire(connection, queue: queue)
                guard await wire.start(), let stream = try? await phone.openBi()
                else { return wire.cancel() }
                await wire.join(stream)
            }
        }
        let (states, told) = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { told.yield($0) }
        listener.start(queue: queue)
        for await state in states {
            if case .ready = state { return listener }
            if case .failed(let error) = state { throw error }
        }
        throw Failure.noPort
    }
}

/// One connection on this Mac.
private struct Wire: Sendable {
    private static let piece = 65_536
    private let connection: NWConnection
    private let queue: DispatchQueue

    init(_ connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    var source: Int? {
        guard case .hostPort(_, let port) = connection.currentPath?.localEndpoint else { return nil }
        return Int(port.rawValue)
    }

    func start() async -> Bool {
        let (states, told) = AsyncStream<NWConnection.State>.makeStream()
        connection.stateUpdateHandler = { told.yield($0) }
        connection.start(queue: queue)
        for await state in states {
            switch state {
            case .ready: return true
            case .failed, .cancelled, .waiting: return false
            default: continue
            }
        }
        return false
    }

    func cancel() { connection.cancel() }

    /// Passes everything on in both directions, until both sides have finished.
    func join(_ stream: BiStream) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                while let data = await read() {
                    do { try await stream.send().writeAll(buf: data) } catch { break }
                }
                try? await stream.send().finish()
            }
            group.addTask {
                while let data = try? await stream.recv().read(sizeLimit: UInt32(Self.piece)), !data.isEmpty {
                    guard await write(data) else { break }
                }
                connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
            }
        }
        connection.cancel()
    }

    private func read() async -> Data? {
        await withCheckedContinuation { waiting in
            connection.receive(minimumIncompleteLength: 1, maximumLength: Self.piece) { data, _, _, _ in
                waiting.resume(returning: data?.isEmpty == false ? data : nil)
            }
        }
    }

    private func write(_ data: Data) async -> Bool {
        await withCheckedContinuation { waiting in
            connection.send(content: data, completion: .contentProcessed { waiting.resume(returning: $0 == nil) })
        }
    }
}
