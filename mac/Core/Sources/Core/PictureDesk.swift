import Foundation

/// Everything that is about moving pictures: the phone's screen on this Mac, and this Mac on the phone.
public struct PictureDesk: Sendable {
    public typealias Give = @Sendable (DisplayRequest) async -> (any ScreenSource)?

    private let takeScreen: (@Sendable (ScreenFeed) async -> Bool)?
    private let giveDisplay: Give?
    private let control: RemoteGate?
    private let giveScreen: Give?

    /// What is left out is refused.
    ///
    /// `takeScreen` shows the phone's screen until it is over, and returns false if nobody has asked for it.
    /// `giveDisplay` makes a display for the phone, and returns nil if nobody has asked for it.
    /// `control` decides about the phone as pointer and keyboard, and `giveScreen` shows it the main display.
    public init(
        takeScreen: (@Sendable (ScreenFeed) async -> Bool)? = nil, giveDisplay: Give? = nil,
        control: RemoteGate? = nil, giveScreen: Give? = nil
    ) {
        self.takeScreen = takeScreen
        self.giveDisplay = giveDisplay
        self.control = control
        self.giveScreen = giveScreen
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

    private func show(_ wanted: DisplayRequest, to phone: Fingerprint, token: String) async -> LinkReply {
        guard let control, let giveScreen, await control.admits(token, from: phone, isUse: true)
        else { return LinkReply(status: 403) }
        guard let screen = await giveScreen(wanted) else { return LinkReply(status: 409) }
        return LinkReply(showing: GuardedScreen(screen: screen, gate: control, token: token, phone: phone))
    }
}
