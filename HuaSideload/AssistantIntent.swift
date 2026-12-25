import AppIntents

// "Hey Siri, Asistana sor": the assistant of the watch app Claude, spoken to on the iPhone.
// Runs without opening the app. Siri asks for the sentence and reads the answer out.
struct AskAssistantIntent: AppIntent {
    static let title: LocalizedStringResource = "Asistana sor"
    static let description = IntentDescription("Evi yönetir, soruları cevaplar ve hatırlatma kurar. Mac açık ve telefon ev Wi-Fi'ında olmalı.")
    static let openAppWhenRun = false
    // It switches things at home, so not for whoever finds the locked phone
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Cümle", requestValueDialog: "Ne yapayım?")
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Asistana sor: \(\.$text)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let answer = await SiriAssistant.answer(to: text)
        return .result(value: answer, dialog: "\(answer)")
    }
}

// Siri knows these without any setup. Every phrase must hold the name of the app; "Asistan" and "Asistana" are
// its other names (INAlternativeAppNames). The Turkish list is in tr.lproj/AppShortcuts.strings
struct AssistantShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskAssistantIntent(),
                    phrases: ["\(.applicationName) sor", "\(.applicationName) söyle", "\(.applicationName) ile konuş", "\(.applicationName) aç"],
                    shortTitle: "Asistana sor", systemImageName: "mic.fill")
    }
}

// Apart from the assistant of the watch, so that neither drops the other's question
@MainActor
enum SiriAssistant {
    private static let home = HomeFeature(), weather = WeatherFeature()
    private static let assistant: WatchAssistant = {
        let assistant = WatchAssistant()
        assistant.home = home
        assistant.weather = weather
        return assistant
    }()

    static func answer(to text: String) async -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "Bir şey duymadım." }
        return await assistant.answer(to: String(text.prefix(1000)), within: 24)
    }
}
