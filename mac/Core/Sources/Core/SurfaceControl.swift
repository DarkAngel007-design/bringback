import Foundation

public struct SurfaceControl: Equatable, Sendable {
    public enum Operation: String, Sendable { case press, fill, focus, schedule }
    public let target: String
    public let operation: Operation
    public let label: String
    public let value: String

    public init?(args: [String: Any]) {
        guard let target = args["target"] as? String, !target.isEmpty,
              let label = args["label"] as? String, !label.isEmpty,
              let name = args["operation"] as? String, let operation = Operation(rawValue: name)
        else { return nil }
        let value = args["value"] as? String ?? ""
        guard (operation == .fill || operation == .schedule) == !value.isEmpty else { return nil }
        self.target = target
        self.operation = operation
        self.label = label
        self.value = value
        if operation == .schedule, !Self.scheduling.contains(label.lowercased()) { return nil }
        if operation == .press, !opensSchedule,
           label.lowercased().contains(#/
               \b(send|schedule|submit|publish|delete|buy|pay|post|purchase|confirm|order|transfer)\b
           /#) {
            return nil
        }
    }

    private static let scheduling = ["send later", "schedule send", "schedule delivery", "schedule"]
    public var opensSchedule: Bool {
        operation == .press && (Self.scheduling + ["send options", "more send options"]).contains(label.lowercased())
    }

    public var sentence: String {
        switch operation {
        case .press: "Press “\(label)” in \(target)"
        case .focus: "Focus “\(label)” in \(target)"
        case .fill: "Fill “\(label)” in \(target) with “\(value)”"
        case .schedule: "Confirm scheduled delivery in \(target) for \(value)"
        }
    }

    public func matches(app: String, site: URL?) -> Bool {
        if let site {
            return site.scheme == "https" && site.user == nil && site.password == nil
                && (site.port == nil || site.port == 443) && site.host()?.lowercased() == target.lowercased()
        }
        return !target.contains(".") && app.caseInsensitiveCompare(target) == .orderedSame
    }

    public func future(at now: Date) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        guard let date = formatter.date(from: value), formatter.string(from: date) == value else { return false }
        return date > now
    }
}

extension SurfaceControl {
    public func verifies(_ fields: [String: String], at now: Date) -> Bool {
        guard future(at: now), let day = fields["date"], let time = fields["time"] else { return false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        guard let date = formatter.date(from: value) else { return false }
        let localDay = DateFormatter.localizedString(from: date, dateStyle: .short, timeStyle: .none)
        let localTime = DateFormatter.localizedString(from: date, dateStyle: .none, timeStyle: .short)
        return (day == String(value.prefix(10)) || day == localDay)
            && (time == String(value.suffix(5)) || time == localTime)
    }
}
