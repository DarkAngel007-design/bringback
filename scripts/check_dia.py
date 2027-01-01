"""Build a local-only copy of the Mac driver for a synthetic Dia window."""

import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[1]
folder = root / "build/dia-check"
(folder / "DiaFixtureCheck.app/Contents/MacOS").mkdir(parents=True, exist_ok=True)
page = folder / "fixture.html"
page.write_text("""<!doctype html><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'">
<title>Bringback fixture</title><h1>Bringback browser check</h1>
<input aria-label="Fixture search"><button>Preview</button><button>Preview</button>""")
driver = (root / "mac/App/SurfaceDriver.swift").read_text()
driver = driver.replace("import AppModel", "").replace("import Core", "")
driver = driver.replace(
    "let name = app.localizedName",
    'app.bundleURL?.path == "/Applications/Dia.app", let name = app.localizedName',
)
driver = driver.replace(
    "action.matches(app: name, site: url)",
    "url.standardizedFileURL == fixture.standardizedFileURL",
)
driver = driver.replace("guard action.matches(app: name, site: site),", "guard site != nil,")
if "action.matches(" in driver:
    raise SystemExit("SurfaceDriver.swift has changed, so this check has to change too.")
(folder / "Driver.swift").write_text(driver)
(folder / "Check.swift").write_text(r"""
import AppKit

let folder = Bundle.main.bundleURL.deletingLastPathComponent()
let fixture = URL(fileURLWithPath: folder.appendingPathComponent("fixture.html").path)
struct HandsTrouble: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}
extension String {
    static func automationStopped(_ reason: String) -> String { reason }
}

@main struct Check {
    @MainActor static func main() async throws {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options) else {
            print("Needs Accessibility for DiaFixtureCheck")
            exit(2)
        }
        let dia = URL(fileURLWithPath: "/Applications/Dia.app")
        try await NSWorkspace.shared.open(
            [fixture], withApplicationAt: dia, configuration: .init())
        try await Task.sleep(for: .seconds(2))
        let fill = SurfaceControl(args: [
            "target": "fixture.example", "operation": "fill",
            "label": "Fixture search", "value": "purple folder"
        ])!
        print(try await SurfaceDriver.run(fill))
        let duplicate = SurfaceControl(args: [
            "target": "fixture.example", "operation": "press", "label": "Preview"
        ])!
        do {
            _ = try await SurfaceDriver.run(duplicate)
            exit(3)
        } catch let problem as HandsTrouble where problem.reason.contains("More than one") {
            print("Duplicate refused")
        }
    }
}
""")
subprocess.run(  # noqa: S603 our own files
    [
        "/usr/bin/swiftc",
        "-swift-version",
        "6",
        "-module-cache-path",
        str(folder / "cache"),
        str(root / "mac/Core/Sources/Core/SurfaceControl.swift"),
        str(folder / "Driver.swift"),
        str(folder / "Check.swift"),
        "-o",
        str(folder / "DiaFixtureCheck.app/Contents/MacOS/DiaFixtureCheck"),
    ],
    check=True,
)
subprocess.run(  # noqa: S603 our own files
    ["/usr/bin/codesign", "--force", "--sign", "-", folder / "DiaFixtureCheck.app"], check=True
)
