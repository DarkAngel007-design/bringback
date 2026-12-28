/// What the phone may do on this Mac. There is no way to run anything else.
public enum RemoteAction: Equatable, Sendable {
    case status, lock
    case awake(Bool)
    /// From 0 to 100.
    case volume(Int)
    case mute(Bool)
    case press(MediaKey)
    /// The Mac itself goes on.
    case displayOff
    /// Whether this Mac watches itself while it is locked.
    case watch(Bool)
    /// The phone has unlocked this Mac, and its person wants it to stay so. For control only.
    case keepUnlocked
    /// Whether the displays of this Mac are black for everybody in the room. For control only.
    case curtain(Bool)
}

/// The keys for music and videos, whichever app plays them.
public enum MediaKey: String, Equatable, Sendable {
    /// Also makes a pause.
    case play
    case next, previous
}

public struct RemoteStatus: Equatable, Sendable {
    public enum Watch: String, Sendable {
        case active = "on"
        case off
        /// The camera has to be allowed at this Mac first.
        case notAllowed = "not_allowed"
    }

    public struct Battery: Equatable, Sendable {
        /// From 0 to 100.
        public let level: Int
        public let isCharging: Bool

        public init(level: Int, isCharging: Bool) {
            self.level = level
            self.isCharging = isCharging
        }
    }

    /// What only newer versions of the phone app know.
    public struct Quick: Equatable, Sendable {
        /// Whether macOS lets this app press the keys for music.
        public let mayPress: Bool
        /// Nil if the speakers cannot be muted.
        public let isMuted: Bool?
        /// Nil for a Mac without one.
        public let battery: Battery?

        public init(mayPress: Bool, isMuted: Bool?, battery: Battery?) {
            self.mayPress = mayPress
            self.isMuted = isMuted
            self.battery = battery
        }

        var fields: [String: Any] {
            var fields: [String: Any] = ["media": mayPress ? "on" : "not_allowed"]
            fields["muted"] = isMuted
            if let battery {
                fields["battery"] = min(max(battery.level, 0), 100)
                fields["charging"] = battery.isCharging
            }
            return fields
        }
    }

    /// Nil if the speakers have no volume to set.
    public let volume: Int?
    public let isAwake: Bool
    /// Whether this Mac shows its lock screen.
    public let isLocked: Bool
    public let watch: Watch
    /// Whether its displays are black, although the phone sees everything.
    public let isCovered: Bool
    public let quick: Quick?

    public init(
        volume: Int?, isAwake: Bool, isLocked: Bool = false, watch: Watch = .off, isCovered: Bool = false,
        quick: Quick? = nil
    ) {
        self.quick = quick
        self.isCovered = isCovered
        self.watch = watch
        self.volume = volume
        self.isAwake = isAwake
        self.isLocked = isLocked
    }
}
