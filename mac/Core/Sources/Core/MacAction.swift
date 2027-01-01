import Foundation

/// Everyday things that this Mac does at once when the person says so. All of them are easy to put right.
public enum MacAction: Equatable, Sendable {
    /// Without a player, the one that runs, or else the one that this Mac has.
    case media(MediaWish, Player?)
    case volume(VolumeWish)
    case folder(Folder)
    /// The app may still ask whether to save something.
    case quit(String)
    /// Spotify lets no other app choose a song by its name, so this shows what it finds.
    case searchSpotify(String)
    case surface(SurfaceControl)
    case draft(gmail: Bool, recipient: String, subject: String, body: String)
    case calendar(title: String, day: String, time: String?)
    case sendSelectedPhoto
    case battery
    case displayOff

    public enum MediaWish: String, Sendable { case play, pause, next, previous }
    public enum Player: String, Sendable, CaseIterable {
        case spotify = "Spotify"
        case music = "Music"
    }

    public enum VolumeWish: Equatable, Sendable {
        /// From 0 to 100.
        case set(Int)
        case change(Int)
        case mute
        case unmute

        /// What follows from the volume right now.
        public func level(from now: Int) -> Int? {
            switch self {
            case .set(let level): min(max(level, 0), 100)
            case .change(let change): min(max(now + change, 0), 100)
            case .mute, .unmute: nil
            }
        }
    }

    public enum Folder: String, Sendable, CaseIterable {
        case downloads, documents, desktop, pictures, movies, home, trash
    }

    /// What the person reads before a yes, and while it happens.
    public var sentence: String {
        switch self {
        case .media(let wish, let player):
            let place = player.map { " on \($0.rawValue)" } ?? ""
            return switch wish {
            case .play: "Play\(place.isEmpty ? " music" : place)"
            case .pause: "Pause\(place.isEmpty ? " the music" : place)"
            case .next: "Next song\(place)"
            case .previous: "Previous song\(place)"
            }
        case .volume(.set(let level)): return "Volume \(min(max(level, 0), 100))%"
        case .volume(.change(let change)): return change > 0 ? "Louder" : "Quieter"
        case .volume(.mute): return "Mute"
        case .volume(.unmute): return "Sound on"
        case .folder(let folder): return "Open \(folder.rawValue.capitalized)"
        case .quit(let app): return "Quit \(app)"
        case .searchSpotify(let words): return "Look for “\(words)” in Spotify"
        case .surface(let control): return control.sentence
        case .draft(let gmail, let recipient, let subject, let body):
            return (gmail ? "Open a Gmail draft" : "Open a mail draft") +
                [recipient, subject, body].filter { !$0.isEmpty }.map { " · " + $0 }.joined()
        case .calendar(let title, let day, let time):
            return "Prepare “\(title)” on your phone for \(day)" + (time.map { " at " + $0 } ?? "")
        case .sendSelectedPhoto: return "Send the selected photo to your phone"
        case .battery: return "Battery"
        case .displayOff: return "Turn the display off"
        }
    }

    /// From a step of the model. Anything that is not exactly one of these is no action.
    init?(tool: String, args: [String: Any]) {
        switch tool {
        case "surface_action":
            guard let control = SurfaceControl(args: args) else { return nil }
            self = .surface(control)
        case "draft_email":
            guard let surface = args["surface"] as? String, ["default", "gmail"].contains(surface) else { return nil }
            let recipient = args["recipient"] as? String ?? ""
            guard recipient.isEmpty || recipient.wholeMatch(of: /[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+/) != nil
            else { return nil }
            self = .draft(gmail: surface == "gmail", recipient: recipient,
                          subject: args["subject"] as? String ?? "", body: args["body"] as? String ?? "")
        case "calendar_on_phone":
            guard let title = args["title"] as? String, let day = args["day"] as? String,
                  SentText(calendar: title, day: day, time: args["time"] as? String) != nil else { return nil }
            self = .calendar(title: title, day: day, time: args["time"] as? String)
        case "play_music":
            guard let wish = (args["wish"] as? String).flatMap(MediaWish.init) else { return nil }
            let name = args["app"] as? String
            let player = name.flatMap(Player.init)
            guard name == nil || player != nil else { return nil }
            self = .media(wish, player)
        case "set_volume":
            switch args["wish"] as? String {
            case "louder": self = .volume(.change(VolumeWish.step))
            case "quieter": self = .volume(.change(-VolumeWish.step))
            case "mute": self = .volume(.mute)
            case "unmute": self = .volume(.unmute)
            case "set":
                guard let level = args["percent"] as? Int, (0...100).contains(level) else { return nil }
                self = .volume(.set(level))
            default: return nil
            }
        default: return nil
        }
    }
}

extension MacAction.VolumeWish {
    /// Two presses of the key.
    public static let step = 12
}
