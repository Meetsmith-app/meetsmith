import AppKit
import MeetsmithCore

// The interface language the user chose in Settings, or the Mac's own on first launch.
// System controls follow it for this run only; nothing is written to the Mac's settings.
L10n.language = L10n.forced ?? UserDefaults.standard.string(forKey: "MeetsmithLanguage").flatMap { code in AppLanguage.allCases.first { $0.code == code } } ?? .preferred
let systemLanguage: [String: Any] = L10n.isHebrew
    ? ["AppleLanguages": ["he"], "AppleLocale": "he_IL", "AppleTextDirection": true, "NSForceRightToLeftWritingDirection": true]
    : ["AppleLanguages": ["en"], "AppleTextDirection": false, "NSForceRightToLeftWritingDirection": false]
UserDefaults.standard.setVolatileDomain(UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain).merging(systemLanguage) { old, _ in old }, forName: UserDefaults.argumentDomain)

let arguments = Array(CommandLine.arguments.dropFirst())

/// Runs a command-line mode and leaves with its result.
@MainActor func command(_ work: @escaping @MainActor () async throws -> Bool) -> Never {
    NSApplication.shared.setActivationPolicy(.prohibited) // no Dock icon and no window
    Task { @MainActor in
        do { exit(try await work() ? 0 : 1) } catch { FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8)); exit(1) }
    }
    NSApplication.shared.run()
    exit(0)
}

switch arguments.first {
case "--mcp":
    do { MCPServer(store: try Store(home: Store.defaultHome, readOnly: true)).run(); exit(0) } catch { FileHandle.standardError.write(Data(tr("There's no data to read yet: \(error.localizedDescription)\n", "אין עדיין נתונים לקריאה: \(error.localizedDescription)\n").utf8)); exit(1) }
case "--selftest": command { try await SelfTest.run() }
case "--probe": command { await Probe.run(seconds: arguments.count >= 2 ? Int(arguments[1]) ?? 60 : 60) }
case "--simulate":
    guard arguments.count >= 3 else { print("--simulate <mic.wav> <system.wav> [--summary]"); exit(2) }
    command { try await Simulation.run(mic: URL(fileURLWithPath: arguments[1]), system: URL(fileURLWithPath: arguments[2]), withSummary: arguments.contains("--summary")) }
case "--snapshots":
    guard arguments.count >= 2 else { print("--snapshots <dir>"); exit(2) }
    command { try await Snapshots.run(folder: URL(fileURLWithPath: arguments[1], isDirectory: true)) }
case "--icon":
    guard arguments.count >= 2 else { print("--icon <file.png>"); exit(2) }
    command { try Snapshots.icon(to: URL(fileURLWithPath: arguments[1])); return true }
default:
    do {
        let delegate = AppDelegate(model: AppModel(services: .live(store: try Store(home: Store.defaultHome))))
        NSApplication.shared.delegate = delegate
        NSApplication.shared.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { NSApplication.shared.run() }
    } catch {
        let alert = NSAlert()
        alert.messageText = tr("Meetsmith couldn't open its data", "Meetsmith לא הצליח לפתוח את הנתונים שלו")
        alert.informativeText = error.localizedDescription
        alert.runModal()
        exit(1)
    }
}
