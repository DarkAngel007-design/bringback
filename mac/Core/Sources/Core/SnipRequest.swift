import CoreGraphics
import Foundation

/// A part of one of this Mac's displays that the phone wants as a picture. See
/// `protocol/schemas/snip.take.schema.json`.
public struct SnipRequest: Equatable, Sendable {
    /// Beginning with the main one.
    public let display: Int
    /// In shares of the display, from its top left corner. All of it is a square with sides of 1.
    public let area: CGRect

    public init(display: Int, area: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) {
        self.display = display
        self.area = area
    }

    /// Refuses anything the schema refuses, and cuts off what lies beyond the edge.
    init?(json: Data) {
        guard let object = MessageText.object(json),
              Set(object.keys) == ["v", "type", "id", "body"], object["v"] as? Int == 1,
              object["type"] as? String == "snip.take",
              let id = object["id"] as? String, FileOffer.isID(id, prefix: "msg_"),
              let body = object["body"] as? [String: Any], Set(body.keys).subtracting(["area"]) == ["display"],
              let display = Self.number(body["display"]).flatMap(Int.init(exactly:)), (0...15).contains(display)
        else { return nil }
        guard let wanted = body["area"] else {
            self.init(display: display)
            return
        }
        guard let fields = wanted as? [String: Any], Set(fields.keys) == ["x", "y", "width", "height"],
              let across = Self.number(fields["x"]), let down = Self.number(fields["y"]),
              let width = Self.number(fields["width"]), let height = Self.number(fields["height"]),
              [across, down, width, height].allSatisfy({ (0...1).contains($0) }), width > 0, height > 0
        else { return nil }
        let area = CGRect(x: across, y: down, width: min(width, 1 - across), height: min(height, 1 - down))
        guard area.width > 0, area.height > 0 else { return nil }
        self.init(display: display, area: area)
    }

    /// JSON's true would count as 1 in Foundation.
    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }
}
