import AppModel
import Core
import SwiftUI

/// How full the phone is, as the menu bar shows it for a Mac.
struct PhoneBatteryView: View {
    let battery: PhoneBattery

    var body: some View {
        HStack(spacing: 4) {
            Text("\(battery.level)%").monospacedDigit()
            Image(systemName: battery.symbol)
        }
        .font(.caption)
        .foregroundStyle(battery.isLow ? .red : .secondary)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(battery.level)%\(battery.isCharging ? ", charging" : "")")
    }
}

extension PhoneBattery {
    /// Time to look for a charger, unless it hangs on one.
    var isLow: Bool { level <= 20 && !isCharging }

    var symbol: String {
        if isCharging { return "battery.100percent.bolt" }
        // The nearest quarter, because there is no picture for anything between.
        return "battery.\((level + 12) / 25 * 25)percent"
    }
}

extension PresenceModel.Battery {
    /// For a phone that is away: how full it was, and when it said so.
    var lastSeen: String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return "Battery was \(now.level)% at \(time)." }
        return "Battery was \(now.level)% on \(date.formatted(.dateTime.day().month())) at \(time)."
    }
}
