import Foundation

/// Everything about seeing and controlling: the phone's screen on this Mac, and this Mac on the phone.
public struct PictureDesk: Sendable {
    public typealias Give = @Sendable (DisplayRequest) async -> (any ScreenSource)?
    /// Answers a question, or does something and answers nil. It throws if that was not possible.
    public typealias Desk = @Sendable (DeskMessage) async throws -> DeskState?
    public typealias Sound = @Sendable (SoundRequest) async -> (any ScreenSource)?
    /// Returns once the voice is over, or false at once if this Mac cannot take it.
    public typealias Voice = @Sendable (ScreenFeed) async -> Bool
    public typealias Unlock = @Sendable (UnlockPassword) async -> UnlockResult
    /// Takes a picture of a part of the screen and sends it to the phone. False if macOS did not let us.
    public typealias Snip = @Sendable (SnipRequest) async -> Bool

    private let takeScreen: (@Sendable (ScreenFeed) async -> Bool)?
    private let giveDisplay: Give?
    private let control: RemoteGate?
    private let giveScreen: Give?
    private let desk: Desk?
    private let unlock: Unlock?
    private let giveSound: Sound?
    private let takeVoice: Voice?
    private let snip: Snip?

    /// What is left out is refused.
    ///
    /// `takeScreen` shows the phone's screen until it is over, and returns false if nobody has asked for it.
    /// `giveDisplay` makes a display for the phone, and returns nil if nobody has asked for it.
    /// `control` decides about the phone as pointer and keyboard, and `giveScreen` shows it the main display.
    /// `desk` knows the open apps and their menus, and `unlock` types at the lock screen.
    /// `giveSound` is what this Mac plays, and `takeVoice` makes the phone its microphone.
    /// `snip` sends a picture of a part of the screen.
    public init(
        takeScreen: (@Sendable (ScreenFeed) async -> Bool)? = nil, giveDisplay: Give? = nil,
        control: RemoteGate? = nil, giveScreen: Give? = nil, desk: Desk? = nil, unlock: Unlock? = nil,
        giveSound: Sound? = nil, takeVoice: Voice? = nil, snip: Snip? = nil
    ) {
        self.takeScreen = takeScreen
        self.giveDisplay = giveDisplay
        self.control = control
        self.giveScreen = giveScreen
        self.desk = desk
        self.unlock = unlock
        self.giveSound = giveSound
        self.takeVoice = takeVoice
        self.snip = snip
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
        case "/v1/snip": return await answerSnip(request)
        case "/v1/sound": return await answerSound(request)
        case "/v1/microphone": return await answerVoice(request)
        case "/v1/display":
            guard let json = await request.body.message(), var wanted = DisplayRequest(json: json)
            else { return LinkReply(status: 400) }
            if let token = request.headers.first(name: "Control-Token") {
                // Earlier versions of the phone app do not say so, and still need it in the picture.
                wanted.hidesPointer = request.headers.first(name: "Pointer") == "phone"
                wanted.number = request.headers.first(name: "Display").flatMap(Int.init) ?? 0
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

    private func answerSnip(_ request: LinkRequest) async -> LinkReply? {
        guard let snip, let control else { return nil }
        guard let token = request.headers.first(name: "Control-Token"),
              await control.admits(token, from: request.device, isUse: true)
        else { return LinkReply(status: 403) }
        guard let json = await request.body.message(), let wanted = SnipRequest(json: json)
        else { return LinkReply(status: 400) }
        return LinkReply(status: await snip(wanted) ? 200 : 409, json: ["v": 1])
    }

    private func answerSound(_ request: LinkRequest) async -> LinkReply? {
        guard let giveSound, let control else { return nil }
        guard let token = request.headers.first(name: "Control-Token"),
              await control.admits(token, from: request.device, isUse: true)
        else { return LinkReply(status: 403) }
        guard let json = await request.body.message(), let wanted = SoundRequest(json: json)
        else { return LinkReply(status: 400) }
        guard let sound = await giveSound(wanted) else { return LinkReply(status: 409) }
        return LinkReply(showing: GuardedScreen(screen: sound, gate: control, token: token, phone: request.device))
    }

    /// The voice counts only for as long as the control is open, and not just when it begins.
    private func answerVoice(_ request: LinkRequest) async -> LinkReply? {
        guard let takeVoice, let control else { return nil }
        guard let token = request.headers.first(name: "Control-Token"),
              await control.admits(token, from: request.device, isUse: true)
        else { return LinkReply(status: 403) }
        let (body, phone) = (request.body, request.device)
        let wasTaken = await takeVoice(ScreenFeed {
            guard await control.admits(token, from: phone, isUse: false) else { return nil }
            return try await body.next()
        })
        return LinkReply(status: wasTaken ? 200 : 409, json: ["v": 1])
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
