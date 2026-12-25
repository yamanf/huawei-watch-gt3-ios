import AVFoundation
import Foundation
import Speech

// "Konuş" on the watch: rings the watch, listens to its microphone during that call and turns the speech into text.
// The text stays here as a draft until the user sends it from the watch. No audio is stored.
@MainActor
final class WatchDictation {
    enum Phase { case idle, ringing, listening, draft(id: String, text: String), failed(String) }
    private(set) var phase: Phase = .idle { didSet { changedAt = Date(); log(phaseName) } }
    var log: (String) -> Void = { _ in }
    // For the log: never the spoken text itself
    private var phaseName: String {
        switch phase {
        case .idle: "idle"
        case .ringing: "ringing the watch"
        case .listening: "listening"
        case .draft(_, let text): "draft of \(text.count) characters"
        case .failed(let why): "failed: \(why)"
        }
    }
    private var changedAt = Date()
    private var spoken = SpokenText()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var timer: Task<Void, Never>?
    private weak var speaker: WatchSpeaker?
    private var run = 0

    static var isAllowed: Bool {
        AVAudioApplication.shared.recordPermission == .granted && SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    nonisolated static func askPermission() async -> Bool {
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
        let mic = await AVAudioApplication.requestRecordPermission()
        return speech && mic
    }

    // What the watch shows instead of the session, or nil
    var reply: [String: Any]? {
        let age = Date().timeIntervalSince(changedAt)
        switch phase {
        case .idle: return nil
        case .ringing: return ["n": "Konuş", "s": "running", "x": "Saat çalıyor: aç ve konuş."]
        case .listening: return ["n": "Konuş", "s": "running", "x": "Dinliyorum..."]
        case .draft(let id, let text): return age < 300 ? ["n": "Konuş", "s": "draft", "x": text, "d": id] : nil
        case .failed(let why): return age < 12 ? ["n": "Konuş", "s": "unknown", "x": why] : nil
        }
    }

    func start(on speaker: WatchSpeaker) {
        switch phase { case .ringing, .listening: return; default: break }
        guard Self.isAllowed else { phase = .failed("Önce telefonda HuaSideload'dan konuşma iznini ver."); return }
        guard speaker.state == .idle else { phase = .failed("Saatin hoparlörü şu an kullanılıyor."); return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "tr-TR")), recognizer.isAvailable else {
            phase = .failed("Türkçe konuşma tanıma şu an kullanılamıyor."); return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        // Stays on the iPhone when it can; otherwise Apple's servers do it
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request
        self.speaker = speaker
        spoken = SpokenText()
        run += 1
        let run = run
        speaker.callerName = "Claude: konuş"
        speaker.onMicAudio = Self.feed(request)
        speaker.onPlaying = { [weak self] in Task { @MainActor in self?.listen(recognizer, run) } }
        speaker.onEnded = { [weak self] in Task { @MainActor in self?.finish(run) } }
        speaker.onFailed = { [weak self] why in Task { @MainActor in
            guard let self, run == self.run else { return }
            switch self.phase { case .ringing, .listening: self.end(.failed(why)); default: break }
        } }
        phase = .ringing
        speaker.ring()
        guard speaker.state == .ringing else { end(.failed(speaker.status ?? "Saat aranamadı.")); return }
        wait(35, run)
    }

    // Called on the audio thread
    private nonisolated static func feed(_ request: SFSpeechAudioBufferRecognitionRequest) -> (AVAudioPCMBuffer) -> Void {
        { request.append($0) }
    }

    private func listen(_ recognizer: SFSpeechRecognizer, _ run: Int) {
        guard run == self.run, case .ringing = phase, let request else { return }
        phase = .listening
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString, last = result?.isFinal == true || error != nil
            Task { @MainActor in self?.heard(text, last: last, run) }
        }
        wait(12, run)
        Task { try? await Task.sleep(for: .seconds(60)); self.finish(run) }
    }

    private func heard(_ text: String?, last: Bool, _ run: Int) {
        guard run == self.run, case .listening = phase else { return }
        if let text, spoken.heard(text) { wait(2.5, run) }   // done after 2.5 s without a new word
        if last || spoken.isFull { finish(run) }
    }

    private func wait(_ seconds: Double, _ run: Int) {
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self.finish(run) }
        }
    }

    private func finish(_ run: Int) {
        guard run == self.run else { return }
        switch phase {
        case .ringing: end(.failed("Arama açılmadı."))
        case .listening:
            let text = spoken.text
            end(text.isEmpty ? .failed("Ses duyulmadı, yeniden dene.") : .draft(id: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(), text: text))
        default: break
        }
    }

    private func end(_ next: Phase) {
        phase = next
        timer?.cancel()
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        speaker?.onPlaying = nil
        speaker?.onEnded = nil
        speaker?.onFailed = nil
        speaker?.onMicAudio = nil
        speaker?.callerName = AppInfo.displayName
        if speaker?.state != .idle { speaker?.stop() }
    }

    func drop() { if case .draft = phase { phase = .idle } }
}
