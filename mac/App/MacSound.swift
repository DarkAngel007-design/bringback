import AppKit
import AppModel
import Core
import SecondScreen
import SwiftUI

/// The real sound of this Mac.
final class RealMacSound: MacSound {
    var hasMicrophone: Bool { PhoneMicrophone.isInstalled }
    func system(_ request: SoundRequest) async throws -> any ScreenSource { try await SystemSound.open(request) }
    func play(_ voice: ScreenFeed) async throws { try await PhoneMicrophone().play(voice) }
    var usesPhone: Bool { PhoneMicrophone.isUsed }
    func giveMicrophoneBack() { PhoneMicrophone.giveBack() }
}

/// Puts the microphone driver where macOS looks for it. macOS asks for the password, and this app never sees it.
@MainActor
enum MicrophoneDriver {
    enum Failure: Error { case notShipped, refused }

    private static let place = "/Library/Audio/Plug-Ins/HAL/BringbackMicrophone.driver"

    static func install() throws {
        guard let driver = Bundle.main.url(forResource: "BringbackMicrophone", withExtension: "driver") else {
            throw Failure.notShipped
        }
        // The sound of this Mac stops for a second, because macOS looks for drivers only when that starts.
        let steps = [
            "rm -rf '\(place)'", "cp -R \(quoted(driver.path)) '\(place)'", "chown -R root:wheel '\(place)'",
            "chmod -R u=rwX,go=rX '\(place)'", "killall coreaudiod"
        ].joined(separator: " && ")
        let text = steps.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"")
        let why = "\(AppInfo.name) adds a microphone to this Mac, so that your apps can hear your phone."
        var problem: NSDictionary?
        NSAppleScript(source: "do shell script \"\(text)\" with prompt \"\(why)\" with administrator privileges")?
            .executeAndReturnError(&problem)
        if problem != nil { throw Failure.refused }
    }

    private static func quoted(_ path: String) -> String { "'" + path.replacing("'", with: "'\\''") + "'" }
}

/// Offers the driver that lets apps on this Mac hear the phone.
struct MicrophoneRow: View {
    let sound: SoundModel
    @State private var isInstalling = false
    @State private var hasFailed = false

    var body: some View {
        HStack {
            Image(systemName: "mic.badge.plus").foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Phone as microphone").font(.callout)
                Text(hasFailed ? "It wasn't installed. Try again" : "Lets every app here hear your phone")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Install…") { install() }.disabled(isInstalling)
        }
        .controlSize(.small)
        .help("Adds a microphone to this Mac. macOS asks for your password once. You choose it on the phone.")
        .task { sound.look() }
    }

    private func install() {
        (isInstalling, hasFailed) = (true, false)
        Task {
            defer { isInstalling = false }
            do { try MicrophoneDriver.install() } catch { return hasFailed = true }
            // macOS needs a moment to find it.
            for _ in 0..<20 where !sound.hasMicrophone {
                try? await Task.sleep(for: .milliseconds(250))
                sound.look()
            }
            hasFailed = !sound.hasMicrophone
        }
    }
}
