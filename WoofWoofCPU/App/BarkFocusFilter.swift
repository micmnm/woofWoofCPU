import AppIntents

/// Focus filter: add "woofWoofCPU" to a Focus in System Settings to silence the bark while it is on.
struct BarkFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Silence bark"
    static let description: IntentDescription? = "Stops the dog barking aloud while this Focus is on."

    @Parameter(title: "Silence bark", default: false)
    var silenceBark: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: silenceBark ? "Bark silenced" : "Bark allowed")
    }

    func perform() async throws -> some IntentResult { .result() }

    /// False when no filter is configured or the lookup fails (never fail closed).
    static func isSilencing() async -> Bool {
        (try? await current)?.silenceBark ?? false
    }
}
