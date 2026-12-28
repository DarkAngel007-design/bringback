import AppModel
import Core
import Foundation
import SecondScreen

/// Says what was wanted, and sends a tiny picture in place of the screen, or a real one with `isReal`.
@Sendable func pretendSnip(
    _ request: SnipRequest, to place: PhoneAddress?, of phone: PairedPhone?, isReal: Bool,
    tell: @Sendable (String) -> Void
) async -> Bool {
    let area = request.area
    let shares = [area.minX, area.minY, area.width, area.height].map { String(format: "%.2f", $0) }
    tell("snip \(request.display) \(shares.joined(separator: " "))")
    let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="
    let real = isReal ? try? await MacSnip.take(request) : nil
    guard let place, let phone, let picture = isReal ? real : Data(base64Encoded: pixel),
          let file = try? SnipFiles().keep(picture)
    else { return false }
    let sender = FileSender(identity: identity, host: place.host, port: place.port, expecting: phone.fingerprint)
    Task {
        try? await sender.send(file)
        _ = SnipFiles().remove(file)
    }
    return true
}
