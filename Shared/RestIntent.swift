import AppIntents

/// −15 s / +15 s / Skip from the lock screen and Dynamic Island. Runs in the app's process.
struct RestIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Adjust rest"
    /// Set by the app at launch; nil inside the widget extension.
    static var handler: (@MainActor (Int) -> Void)?

    @Parameter(title: "Seconds to add (0 skips)") var change: Int

    init() {}
    init(change: Int) { self.change = change }

    func perform() async throws -> some IntentResult {
        await RestIntent.handler?(change)
        return .result()
    }
}
