import Foundation
import AppIntents

@available(iOS 16.0, *)
enum WidgetCommand: String, AppEnum {
    case toggle, backward, forward
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Playback command"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .toggle: "Play or pause", .backward: "Skip backward", .forward: "Skip forward"
    ]
}

@available(iOS 17.0, *)
struct ABSWidgetPlaybackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Audiobookshelf playback"
    static var openAppWhenRun = false
    static var isDiscoverable = false
    @Parameter(title: "Session") var sessionID: String
    @Parameter(title: "Command") var command: WidgetCommand

    init() {}
    init(sessionID: String, command: WidgetCommand) {
        self.sessionID = sessionID
        self.command = command
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !ABS_WIDGET_EXTENSION
        await WidgetPlaybackBridge.perform(sessionID: sessionID, command: command)
        #endif
        return .result()
    }
}
