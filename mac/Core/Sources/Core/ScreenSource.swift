import Foundation

/// The size of the phone's screen, and how good the picture for it should be. See `display.open.schema.json`.
public struct DisplayRequest: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// Over the internet, a smaller picture is smoother.
    public let isLow: Bool
    /// The phone draws the pointer itself, where the finger wants it. In the picture, it would always come late.
    public internal(set) var hidesPointer = false
    /// Which display of this Mac, beginning with the main one.
    public package(set) var number = 0

    public init(width: Int, height: Int, isLow: Bool) {
        self.width = width
        self.height = height
        self.isLow = isLow
    }

    /// How much smaller a display has to become to fit into what the phone can draw. A display may stand upright, and
    /// video chips do not mind. Never more than 1.
    public func scale(width: Double, height: Double) -> Double {
        let (long, short) = (Double(max(self.width, self.height)), Double(min(self.width, self.height)))
        return min(1, long / max(width, height), short / min(width, height))
    }

    /// Refuses anything the schema refuses.
    init?(json: Data) {
        guard let object = MessageText.object(json),
              Set(object.keys) == ["v", "type", "id", "body"], object["v"] as? Int == 1,
              object["type"] as? String == "display.open",
              let id = object["id"] as? String, FileOffer.isID(id, prefix: "msg_"),
              let body = object["body"] as? [String: Any], Set(body.keys) == ["width", "height", "quality"],
              let width = body["width"] as? Int, let height = body["height"] as? Int,
              (320...8192).contains(width), (320...8192).contains(height),
              let quality = body["quality"] as? String, ["high", "low"].contains(quality)
        else { return nil }
        self.init(width: width, height: height, isLow: quality == "low")
    }
}

/// Something to show on the phone.
public protocol ScreenSource: Sendable {
    /// Waits for the next part. Nil when it is over. It has to return at least every few seconds.
    func next() async -> ScreenPart?
    /// Called once, when nobody looks any more.
    func close() async
    /// How many displays the phone can choose from.
    var displays: Int { get }
}

extension ScreenSource {
    public var displays: Int { 1 }
}

/// Shows something only for as long as the gate is open. Looking counts as use, so it stays open meanwhile.
actor GuardedScreen: ScreenSource {
    private let screen: any ScreenSource
    nonisolated var displays: Int { screen.displays }
    private let gate: RemoteGate
    private let token: String
    private let phone: Fingerprint
    private var asked = ContinuousClock.now

    init(screen: any ScreenSource, gate: RemoteGate, token: String, phone: Fingerprint) {
        self.screen = screen
        self.gate = gate
        self.token = token
        self.phone = phone
    }

    func next() async -> ScreenPart? {
        // Not for each of sixty pictures a second to make it longer, but for each of them to be allowed.
        let isLong = ContinuousClock.now - asked > .seconds(20)
        if isLong { asked = .now }
        guard await gate.admits(token, from: phone, isUse: isLong) else { return nil }
        return await screen.next()
    }

    func close() async { await screen.close() }
}
