import AppIntents

extension WatchModel {
    /// The one model of this process: the screens and the intent share it, so nothing else writes its file.
    static let shared = WatchModel()
}

/// "Log an IOI" on the watch, through the same path as the Log button.
struct LogIOIIntent: AppIntent {
    static let title: LocalizedStringResource = "Log an IOI"

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = WatchModel.shared
        // Waiting first keeps the limits and the answer true.
        await model.waitForPhone()
        // What is said can be heard by others, so it never says how many.
        let dialog: IntentDialog = switch model.record() {
        case .saved: "Logged."
        case .alreadyLogged: "Already logged."
        case .dayFull: "Not logged. That's plenty for today."
        case .notSaved: "Not saved. Nothing was logged."
        case .refused(.signedOut): "Not logged. Sign in on your iPhone."
        // Says nothing about age: others may hear.
        case .refused: "Not logged. Open IOI on your iPhone."
        }
        return .result(dialog: dialog)
    }
}

struct AppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LogIOIIntent(),
                    phrases: ["Log an \(.applicationName)",
                              "Log \(.applicationName)",
                              "Add an \(.applicationName)"],
                    shortTitle: "Log an IOI",
                    systemImageName: "circle")
    }
}
