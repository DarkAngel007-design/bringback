import Core
import Foundation

/// One request without an "and" in it, such as "turn it down a bit".
struct Phrase {
    /// In small letters, without "um", "please" and the like.
    private let bare: String
    private let id: String
    private let apps: [String]
    /// With its capitals, which matter in a text and in a link.
    private let original: String

    init(_ words: String, id: String, apps: [String]) {
        original = words
        var bare = words.lowercased().replacing("’", with: "'")
            .replacing(/(?:^|[\s,]+)(?:um+|uh+|uhm|hmm+|er|you know)(?=[\s,.]|$)[,.]*/, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        // Several of them can stand in front of each other: "okay so can you please".
        let polite = #/
            ^(?:please|can\syou|could\syou|would\syou|will\syou|i\swant\syou\sto|i\sneed\syou\sto|i\swant\sto|
            i'd\slike\sto|let's|okay|ok|so|just|now|hey|also|then|and|quickly)[\s,]+
        /#
        while let found = bare.prefixMatch(of: polite) { bare.removeSubrange(found.range) }
        let after = #/
            [\s,]+(?:please|for\sme|right\snow|now|quickly|real\squick|thanks|thank\syou|again|
            in\s(?:the|my|a)\sbrowser|on\smy\smac|on\sthe\smac)$
        /#
        while let found = bare.firstMatch(of: after) { bare.removeSubrange(found.range) }
        // What macOS makes of a hesitation: "you have open Notes".
        if let found = bare.prefixMatch(of: Self.noise) { bare.removeSubrange(found.range) }
        self.bare = bare.replacing(Self.pause, with: "pause")
        self.id = id
        self.apps = apps
    }

    private nonisolated(unsafe) static let noise =
        #/
            (?:(?:you|you've|have|gum|hum|come|some|a|the|i|oh|them)[\s,.]+){1,2}(?=(?:open|play|pause|turn|set|
            lock|search|put|next|skip|mute|close)\b)
        /#
    /// "Pause" is short, and macOS writes many things for it. With "the music" behind it, there is no doubt.
    private nonisolated(unsafe) static let pause =
        #/
            ^(?:cause|because|paws|pose|paused|post|pass|past|1st|first|boss|pours|horse|pulse|
            polls)(?=\s(?:the\s|this\s|my\s)?(?:music|song|track|video|spotify)$)
        /#

    /// Nil if it is not clear.
    var steps: [DeviceStep]? {
        if let text = PassedOn.text(in: original) { return [.quick(.textToPhone(text))] }
        if bare.wholeMatch(of: #/
            lock\s(?:it|up|(?:the\s|my\s|this\s)?(?:mac|mack|map|macbook|screen|computer|laptop))
        /#) != nil {
            return [.quick(.lockMac)]
        }
        if bare.wholeMatch(of: #/
            (?:send|share|copy|put)\s(?:this|that|the\sselected)\s(?:photo|picture|image)\s(?:to|on)\s
            (?:my\s|the\s)?(?:phone|android)
        /#) != nil {
            return [.quick(.mac(.sendSelectedPhoto))]
        }
        if let action = volume ?? media ?? search ?? other { return [.quick(action)] }
        if let match = bare.wholeMatch(of: /(?:put|send|share|copy|get) (.+?) (?:on|to|onto) (?:my |the )?phone/) {
            return file(String(match.1)).map { [.find(id: id, words: $0), .fileToPhone(id)] }
        }
        guard let match = bare.wholeMatch(of: #/
            (?:open|launch|start|show\sme|go\sto|bring\sup)(?:\sup|\swith)?\s(?:the\s|my\s)?(.+)
        /#) else {
            return nil
        }
        return open(String(match.1))
    }

    // MARK: Opening

    private func open(_ name: String) -> [DeviceStep]? {
        if let action = one(name) { return [.quick(action)] }
        // "VS Code and Chrome", if each of them is something to open.
        let names = name.split(separator: /[\s,]*(?:,|\band\b)[\s,]*(?:and\s+)?(?:the |my )?/).map(String.init)
        let each = names.compactMap(one)
        if names.count > 1, each.count == names.count { return each.map(DeviceStep.quick) }
        // "Spotify and the slides from lecture 4". Without an app in it, "research and development" is one file.
        if names.count > 1, !each.isEmpty {
            let mixed = names.enumerated().map { number, name -> [DeviceStep]? in
                if let action = one(name) { return [.quick(action)] }
                return file(name).map { [.find(id: "\(id)_\(number)", words: $0), .openFile("\(id)_\(number)")] }
            }
            if mixed.allSatisfy({ $0 != nil }) { return mixed.compactMap { $0 }.flatMap { $0 } }
        }
        return file(name).map { [.find(id: id, words: $0), .openFile(id)] }
    }

    private func one(_ name: String) -> QuickAction? {
        if let match = name.wholeMatch(of: /(?:the |my )?(\w+)(?: folder)?/),
           let folder = MacAction.Folder(rawValue: String(match.1) == "download" ? "downloads" : String(match.1)),
           name.hasSuffix("folder") || AppFinder.find(name, in: apps) == nil {
            return .mac(.folder(folder))
        }
        if name.wholeMatch(of: /(?:photos?|images?) folder/) != nil { return .mac(.folder(.pictures)) }
        // "The Notes app" is Notes, but "What's app" is WhatsApp.
        let short = name.replacing(/\sapp$/, with: "")
        let site = Self.sites[name.replacing(" ", with: "")]
        // "Google" is the page, also if Google Chrome is there.
        if let app = AppFinder.find(name, in: apps) ?? AppFinder.find(short, in: apps),
           site == nil || AppFinder.isExact(name, app) { return .openApp(app) }
        // Only usual endings, because "report.pdf" is a file.
        let isAddress = name.wholeMatch(of: /(?:[a-z0-9-]+\.)+(?:com|org|net|edu|gov|in|io|dev|ai|co|app)/) != nil
        guard let host = isAddress ? name : site else { return nil }
        return URL(string: "https://\(host)").map(QuickAction.openLink)
    }

    /// Sites that people call by name. An app with the same name comes first.
    private static let sites = [
        "youtube": "www.youtube.com", "gmail": "mail.google.com", "google": "www.google.com",
        "github": "github.com", "gethub": "github.com", "wikipedia": "www.wikipedia.org",
        "linkedin": "www.linkedin.com",
        "instagram": "www.instagram.com", "netflix": "www.netflix.com", "reddit": "www.reddit.com",
        "chatgpt": "chatgpt.com", "claude": "claude.ai", "amazon": "www.amazon.com", "twitter": "x.com"
    ]

    /// Nil for what cannot be the name of one file. "The word milk" and "this" are a text, not a file.
    private func file(_ name: String) -> String? {
        let text = /^(?:the )?(?:word|words|text|message|link|this|that|it|all|some|last|latest|newest)\b/
        // "Mail, actually no, the calendar" is no name either, and "on Google" is not on this Mac.
        let isOther = name.contains(",") || name.firstMatch(of: text) != nil
            || name.firstMatch(of: QuickWords.doubts) != nil
            || name.firstMatch(of: /\b(?:on|in) (?:google|the web|the internet|the browser)\b/) != nil
            || name.firstMatch(of: /\b(?:and|or|then|that|which|what)\b/) != nil
        return isOther || name.count > 60 || FileWords.split(name).allSatisfy { $0.count < 3 } ? nil : name
    }

    // MARK: Music

    private var media: QuickAction? {
        var words = bare
        var player: MacAction.Player?
        if let match = words.firstMatch(of: #/
            \s*\b(?:on|in|from|with|using)\s(?:the\s)?(spotify|apple\smusic|music\sapp|music)$
        /#) {
            player = match.1 == "spotify" ? .spotify : .music
            words.removeSubrange(match.range)
        }
        func does(_ wish: MacAction.MediaWish) -> QuickAction { .mac(.media(wish, player)) }
        let song = "(?:the |this |my |that )?(?:music|song|songs|track|tune|playback|video|audio|sound|it|spotify)"
        func fits(_ pattern: String) -> Bool {
            words.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil
        }
        if fits("(?:pause|stop|hold)(?: playing)?(?: \(song))?") { return does(.pause) }
        if fits(
            "(?:(?:play|skip to|go to) )?(?:the )?next(?: (?:one|song|track))?"
                + "|skip(?: (?:this|\(song)))?(?: one)?"
        ) {
            return does(.next)
        }
        if fits(
            "(?:(?:play|go to|go back to) )?(?:the )?(?:previous|last) (?:one|song|track)"
                + "|go back a (?:song|track)"
        ),
           !words.hasPrefix("play the last") && !words.hasPrefix("play last") {
            return does(.previous)
        }
        // "Put some music on", "put on my music".
        if fits("put (?:on )?(?:some |the |my |a )?(?:music|songs?|playlist)(?: back)?(?: on)?") {
            return does(.play)
        }
        guard let match = words.wholeMatch(of: #/
            (?:play|resume|continue|start\splaying|unpause|keep\splaying)(?:\s(.+))?
        /#) else {
            return nil
        }
        let what = match.1.map(String.init) ?? ""
        if what == "spotify" { return .mac(.media(.play, .spotify)) }
        // Whatever the order of these words, they mean the same: go on where it was.
        if what.split(separator: " ").allSatisfy({ Self.anything.contains(String($0)) }) { return does(.play) }
        return find(what, in: player)
    }

    /// "The music which I last heard", "my last played song", "some music", "from where I left off".
    private static let anything: Set<String> = [
        "the", "my", "some", "a", "any", "last", "latest", "recent", "recently", "most", "previous", "same", "heard",
        "played", "playing", "listened", "listening", "music", "song", "songs", "track", "tracks", "playlist", "tune",
        "i", "was", "had", "have", "been", "we", "to", "it", "that", "which", "what", "whatever", "where", "from",
        "left", "off", "of", "thing", "one", "again", "before", "earlier", "audio", "stuff", "something",
        "on", "back", "were",
        "stopped", "paused", "time", "just", "is", "there", "in"
    ]

    /// A song by name. No player lets another app start one, so the best that can be done is to show it.
    private func find(_ what: String, in player: MacAction.Player?) -> QuickAction? {
        if let match = what.wholeMatch(of: #/
            (.+?)\s(?:on|in|from)\s(?:youtube|you\stube)
        /#) { return Self.youTube(String(match.1)) }
        let what = what
            .replacing(/^(?:the )?(?:song|album|playlist|artist|track|band)s? (?:called |named |by )?/, with: "")
            .replacing(/\sfrom the (?:beginning|start|first|second|third|last)\b.*$/, with: "")
        guard !what.isEmpty, what.count <= 80,
              what.firstMatch(of: /\b(?:game|movie|film|video|podcast)\b/) == nil else { return nil }
        let hasSpotify = AppFinder.find("Spotify", in: apps) != nil
        return player != .music && hasSpotify ? .mac(.searchSpotify(what)) : player == nil ? Self.youTube(what) : nil
    }

    // MARK: Sound, looking things up, and the rest

    private var volume: QuickAction? {
        func does(_ wish: MacAction.VolumeWish) -> QuickAction { .mac(.volume(wish)) }
        if bare.wholeMatch(of: #/
            (?:mute|silence)(?:\s(?:it|(?:the\s|my\s)?(?:mac|sound|volume|music|audio|computer)))?
        /#) != nil {
            return does(.mute)
        }
        if bare.wholeMatch(of: #/
            unmute(?:\s(?:it|(?:the\s|my\s)?(?:mac|sound|volume|music|audio|computer)))?|
            turn\sthe\ssound\s(?:back\s)?on
        /#) != nil {
            return does(.unmute)
        }
        let isAbout = bare.firstMatch(of: /\b(?:volume|sound|louder|quieter|softer)\b/) != nil
            || bare.wholeMatch(of: #/
                turn\s(?:it|the\smusic|this|that)\s(?:up|down)(?:\s.+)?|turn\s(?:up|down)\sthe\smusic(?:\s.+)?
            /#) != nil
        guard isAbout, bare.firstMatch(of: #/
            \b(?:setting|settings|phone|file|search|open|what|video)\b
        /#) == nil else { return nil }
        if let match = bare.firstMatch(of: /\b(?:to|at|volume)\s+(\d{1,3})\b/), let level = Int(match.1), level <= 100 {
            return does(.set(level))
        }
        if bare.firstMatch(of: /\b(?:max|maximum|full|all the way up)\b/) != nil { return does(.set(100)) }
        if bare.firstMatch(of: /\bhalf\b/) != nil { return does(.set(50)) }
        // A number that it does not understand is not "a bit".
        guard bare.firstMatch(of: /\d/) == nil else { return nil }
        let step = bare.firstMatch(of: /\b(?:little|bit|slightly|touch)\b/) != nil ? 6
            : bare.firstMatch(of: /\b(?:lot|much|way)\b/) != nil ? 25 : MacAction.VolumeWish.step
        if bare.firstMatch(of: /\b(?:up|louder|increase|raise|higher)\b/) != nil { return does(.change(step)) }
        if bare.firstMatch(of: /\b(?:down|quieter|softer|decrease|lower|reduce)\b/) != nil {
            return does(.change(-step))
        }
        return nil
    }

    private var search: QuickAction? {
        if let match = bare.wholeMatch(of: /(?:show me|find me|find|search for|look for) (.+) (?:on|with|in) google/) {
            return Self.link("www.google.com", "/search", "q", String(match.1))
        }
        if let match = bare.wholeMatch(of: #/
            (?:search|look)\s(?:on\s|in\s)?(?:youtube|you\stube)\sfor\s(.+)|(?:search|
            look)\sfor\s(.+)\son\s(?:youtube|you\stube)
        /#) {
            return (match.1 ?? match.2).flatMap { Self.youTube(String($0)) }
        }
        guard let match = bare.wholeMatch(
            of: #/
                (?:google|look\sup|search\s(?:on\s|in\s)?(?:google|the\sweb|the\sinternet|online|web)(?:\sfor)?|
                search\sfor|search)\s(.+?)(?:\s(?:on|in)\s(?:google|the\sweb|the\sinternet|chrome|safari))?
            /#
        ) else { return nil }
        // "Search for the fee receipt" is a file, and only the model can tell.
        let what = String(match.1)
        let isWeb = bare.firstMatch(of: /\b(?:google|web|internet|online|look up)\b/) != nil
        return isWeb && what != "chrome" ? Self.link("www.google.com", "/search", "q", what) : nil
    }

    private var other: QuickAction? {
        if bare.firstMatch(of: /\bbattery\b/) != nil, bare.split(separator: " ").count <= 9,
           bare.firstMatch(of: /\b(?:phone|settings?|open)\b/) == nil {
            return .mac(.battery)
        }
        if bare.wholeMatch(of: #/
            (?:turn|switch)\s(?:off\s(?:the\s|my\s)?(?:display|screen|monitor)|(?:the\s|my\s)?(?:display|screen|
            monitor)\soff)
        /#) != nil {
            return .mac(.displayOff)
        }
        if let match = bare.wholeMatch(of: /(?:quit|close|exit) (?:the |my )?(.+?)(?: app)?/) {
            return AppFinder.find(String(match.1), in: apps).map { .mac(.quit($0)) }
        }
        return nil
    }

    private static func youTube(_ words: String) -> QuickAction? {
        link("www.youtube.com", "/results", "search_query", words)
    }

    /// The words can only become the text that is searched for, whatever is in them.
    private static func link(_ host: String, _ path: String, _ name: String, _ words: String) -> QuickAction? {
        var parts = URLComponents()
        (parts.scheme, parts.host, parts.path) = ("https", host, path)
        parts.queryItems = [URLQueryItem(name: name, value: words)]
        return parts.url.map(QuickAction.openLink)
    }
}
