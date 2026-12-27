import Foundation

/// Everything about seeing and controlling: the phone's screen on this Mac, and this Mac on the phone.
public struct PictureDesk: Sendable {
    public typealias Give = @Sendable (DisplayRequest) async -> (any ScreenSource)?
    /// Answers a question, or does something and answers nil. It throws if that was not possible.
    public typealias Desk = @Sendable (DeskMessage) async throws -> DeskState?
    public typealias Unlock = @Sendable (UnlockPassword) async -> UnlockResult

    private let takeScreen: (@Sendable (ScreenFeed) async -> Bool)?
    private let giveDisplay: Give?
    private let control: RemoteGate?
    private let giveScreen: Give?
    private let desk: Desk?
    private let unlock: Unlock?

    /// What is left out is refused.
    ///
    /// `takeScreen` shows the phone's screen until it is over, and returns false if nobody has asked for it.
    /// `giveDisplay` makes a display for the phone, and returns nil if nobody has asked for it.
    /// `control` decides about the phone as pointer and keyboard, and `giveScreen` shows it the main display.
    /// `desk` knows the open apps and their menus, and `unlock` types at the lock screen.
    public init(
        takeScreen: (@Sendable (ScreenFeed) async -> Bool)? = nil, giveDisplay: Give? = nil,
        control: RemoteGate? = nil, giveScreen: Give? = nil, desk: Desk? = nil, unlock: Unlock? = nil
    ) {
        self.takeScreen = takeScreen
        self.giveDisplay = giveDisplay
        self.control = control
        self.giveScreen = giveScreen
        self.desk = desk
        self.unlock = unlock
    }

    /// Nil if the request is about something else.
    func answer(_ request: LinkRequest, mac: Fingerprint) async -> LinkReply? {
        guard request.method == "POST" else { return nil }
        switch request.path {
        case "/v1/screen":
            guard let takeScreen else { return nil }
            let wasWanted = await takeScreen(ScreenFeed { try await request.body.next() })
            return LinkReply(status: wasWanted ? 200 : 409, json: ["v": 1])
        case "/v1/control":
            return await control?.answer(request.body.message(), from: request.device, mac: mac)
        case "/v1/desk":
            return await answerDesk(request)
        case "/v1/unlock":
            return await answerUnlock(request)
        case "/v1/display":
            guard let json = await request.body.message(), let wanted = DisplayRequest(json: json)
            else { return LinkReply(status: 400) }
            if let token = request.headers.first(name: "Control-Token") {
                return await show(wanted, to: request.device, token: token)
            }
            return await giveDisplay?(wanted).map(LinkReply.init(showing:)) ?? LinkReply(status: 409)
        default: return nil
        }
    }

    private func answerDesk(_ request: LinkRequest) async -> LinkReply? {
        guard let desk, let control else { return nil }
        guard let token = request.headers.first(name: "Control-Token"),
              await control.admits(token, from: request.device, isUse: true)
        else { return LinkReply(status: 403) }
        guard let json = await request.body.message(), let message = DeskMessage(json: json)
        else { return LinkReply(status: 400) }
        do {
            guard let state = try await desk(message) else { return LinkReply(status: 200, json: ["v": 1]) }
            let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state))
            return LinkReply(status: 200, json: [
                "v": 1, "type": "desk.state", "id": "msg_" + UUID().uuidString.lowercased(), "body": body
            ])
        } catch {
            return LinkReply(status: 409)
        }
    }

    /// Only for the lock that a finger opens, and no PIN.
    private func answerUnlock(_ request: LinkRequest) async -> LinkReply? {
        guard let unlock, let control else { return nil }
        guard let token = request.headers.first(name: "Control-Token"),
              await control.admits(token, from: request.device, isUse: true)
        else { return LinkReply(status: 403) }
        guard let json = await request.body.message(), let password = UnlockPassword(json: json)
        else { return LinkReply(status: 400) }
        let result = await unlock(password)
        return LinkReply(status: 200, json: [
            "v": 1, "type": "unlock.reply", "id": "msg_" + UUID().uuidString.lowercased(),
            "body": ["result": result.rawValue]
        ])
    }

    private func show(_ wanted: DisplayRequest, to phone: Fingerprint, token: String) async -> LinkReply {
        guard let control, let giveScreen, await control.admits(token, from: phone, isUse: true)
        else { return LinkReply(status: 403) }
        guard let screen = await giveScreen(wanted) else { return LinkReply(status: 409) }
        return LinkReply(showing: GuardedScreen(screen: screen, gate: control, token: token, phone: phone))
    }
}
