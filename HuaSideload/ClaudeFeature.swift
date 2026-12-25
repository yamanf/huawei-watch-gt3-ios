import CryptoKit
import Foundation
import Network
import Security
import SwiftUI
import UserNotifications

// Phone side of the Claude watch app: passes its requests to the helper on the Mac (claude-link/main.swift)
// over the local network, encrypted with a key that only this phone and the Mac have.
@MainActor
final class ClaudeFeature: ObservableObject, WatchFeature {
    static let commands = ["status", "continue", "test", "summary", "next", "changes", "stop"]
    private weak var host: WatchFeatureHost?
    @Published private(set) var result = ""
    @Published private(set) var testing = false
    @Published private(set) var canTalk = WatchDictation.isAllowed
    private let dictation = WatchDictation()
    let assistant = WatchAssistant()
    // The request the watch is showing: an answer is signed for exactly this text
    private var asked: (id: String, text: String)?

    var watchPackages: [String] { ["com.example.huasideload.maclink"] }

    func attach(to host: WatchFeatureHost) {
        self.host = host
        dictation.log = { [weak self] in self?.host?.log(.info, "Dictation: " + $0) }
        assistant.host = host
    }

    func watchActive() { assistant.remindIfDue() }
    // Testing from a Mac: HUASIDELOAD_ASK="Ev kaç derece" asks the assistant as if it had been spoken and logs the answer
    private static var askedFromMac = false
    func watchPaired() {
        assistant.remindIfDue()
        // HUASIDELOAD_SIRI does the same through the code Siri runs
        if let text = ProcessInfo.processInfo.environment["HUASIDELOAD_SIRI"], !Self.askedFromMac {
            Self.askedFromMac = true
            Task {
                let start = Date(), answer = await SiriAssistant.answer(to: text)
                host?.log(.info, "Mac: siri after \(Int(Date().timeIntervalSince(start) * 1000)) ms: \(answer)")
            }
        }
        guard let text = ProcessInfo.processInfo.environment["HUASIDELOAD_ASK"], !Self.askedFromMac else { return }
        Self.askedFromMac = true
        Task {
            let start = Date()
            await assistant.ask(text) { [weak self] in
                self?.host?.log(.info, "Mac: assistant after \(Int(Date().timeIntervalSince(start) * 1000)) ms: \($0["s"] ?? "") \($0["x"] ?? "")")
            }
            host?.log(.info, "Mac: assistant done")
        }
    }

    func handle(_ message: [String: Any], from package: String) async -> Bool {
        guard message["t"] as? String == "claude", let command = message["c"] as? String, Self.commands.contains(command) || ["allow", "deny", "talk", "send", "drop", "list", "open", "auto"].contains(command),
              let bridge = host?.bridge(for: package) else { return false }
        if !["status", "list", "open"].contains(command) { host?.log(.info, "Claude watch app: \(command)") }
        // The chat chosen on the watch; every answer names it, so the watch can leave out one for another chat
        let chat = (message["o"] as? String).flatMap { $0.count == 8 && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } ? $0 : nil }
        let toChat = chat.map { " " + $0 } ?? ""
        let toAssistant = message["o"] as? String == "assist"
        host?.inBackground("claude") {
            if command == "auto" { self.assistant.listensAtOnce.toggle() }
            if toAssistant, ["open", "status", "talk", "send", "drop"].contains(command) {
                await self.handleAssistant(command, draft: message["d"] as? String, bridge)
                return
            }
            if command == "list" || command == "auto" {
                var reply = await ClaudeLink.ask("list") ?? ["l": [Any]()]
                reply["t"] = "claude"
                reply["k"] = "list"
                reply["u"] = self.assistant.listensAtOnce ? 1 : 0
                self.host?.log(.info, "Claude watch app: menu opened, \((reply["l"] as? [Any])?.count ?? 0) chats")
                bridge.send(reply)
                return
            }
            var line = Self.commands.contains(command) && command != "stop" ? command + toChat : command
            if command == "talk", let speaker = self.host?.speaker { self.dictation.start(on: speaker) }
            if command == "drop" { self.dictation.drop() }
            if command == "send" {
                guard case .draft(let id, let text) = self.dictation.phase, id == message["d"] as? String else {
                    bridge.send(["t": "claude", "s": "unknown", "n": "Konuş", "x": "Bu metin artık yok, yeniden konuş."])
                    return
                }
                let time = String(Int(Date().timeIntervalSince1970))
                guard let signature = PhoneKey.sign((chat.map { "claude-saat-say-v2\n\($0)" } ?? "claude-saat-say-v1") + "\n\(id)\n\(time)\n\(text)") else {
                    bridge.send(["t": "claude", "s": "unknown", "n": "Konuş", "x": "Metin imzalanamadı, gönderilmedi."])
                    return
                }
                line = "say \(id) \(time) \(signature) \(Data(text.utf8).base64EncodedString())\(toChat)"
            } else if ["status", "talk", "drop"].contains(command) {
                if var reply = self.dictation.reply {
                    reply["t"] = "claude"
                    bridge.send(reply)
                    return
                }
                line = "status" + toChat
            }
            if command == "allow" || command == "deny" {
                guard let asked = self.asked, asked.id == message["a"] as? String,
                      let signature = PhoneKey.sign("claude-saat-v1\n\(asked.id)\n\(command)\n\(asked.text)") else {
                    bridge.send(["t": "claude", "s": "unknown", "n": "Claude", "x": "Cevap gönderilemedi, Mac'te onayla."])
                    return
                }
                line = "\(command) \(asked.id) \(signature)"
                self.asked = nil
            }
            var reply = await ClaudeLink.ask(line) ?? ["s": "offline", "n": "Claude", "x": "Mac'e ulaşılamadı. Mac açık ve aynı Wi-Fi'da mı?"]
            if let id = reply["a"] as? String, let text = reply["x"] as? String { self.asked = (id, text) }
            if command == "send", reply.removeValue(forKey: "ok") as? Bool == true { self.dictation.drop() }
            reply["t"] = "claude"
            reply["o"] = toAssistant ? "assist" : chat ?? ""
            bridge.send(reply)
        }
        return true
    }

    // The answer if it comes within a second, otherwise nil at once
    private static func quick(_ work: @escaping @MainActor () async -> [String: Any]?) async -> [String: Any]? {
        await withCheckedContinuation { done in
            var open = true   // only touched on the main actor
            @MainActor func finish(_ value: [String: Any]?) { if open { open = false; done.resume(returning: value) } }
            Task { @MainActor in finish(await work()) }
            Task { @MainActor in try? await Task.sleep(for: .seconds(1)); finish(nil) }
        }
    }

    private func handleAssistant(_ command: String, draft: String?, _ bridge: WatchAppBridge) async {
        func send(_ reply: [String: Any]) {
            var reply = reply
            reply["t"] = "claude"
            reply["o"] = "assist"
            bridge.send(reply)
        }
        func listen() { assistant.clear(); if let speaker = host?.speaker { dictation.start(on: speaker) } }
        switch command {
        case "talk": listen()
        case "drop": dictation.drop(); assistant.clear()
        case "send":
            guard case .draft(let id, let text) = dictation.phase, id == draft else {
                return send(["s": "unknown", "n": "Asistan", "x": "Bu metin artık yok, yeniden konuş."])
            }
            dictation.drop()
            await assistant.ask(text) { send($0) }
            return
        case "open":
            // Opened to speak: an old answer does not matter, and a slow Mac is waited for only briefly. A step that waits for approval comes first
            guard assistant.listensAtOnce, dictation.reply == nil, !assistant.isThinking else { break }
            if let mac = await Self.quick({ await ClaudeLink.ask("status") }), let id = mac["a"] as? String, let text = mac["x"] as? String {
                asked = (id, text)
                return send(mac)
            }
            listen()
            host?.log(.info, "Assistant: opened, listening at once")
        default: break
        }
        if var reply = dictation.reply { reply["n"] = "Asistan"; return send(reply) }
        if assistant.isThinking { await assistant.advance { send($0) }; if let reply = assistant.reply { send(reply) }; return }
        // A step of Claude that waits for approval comes first
        let mac = await ClaudeLink.ask("status")
        if let mac, let id = mac["a"] as? String, let text = mac["x"] as? String { asked = (id, text); return send(mac) }
        if var reply = dictation.reply { reply["n"] = "Asistan"; return send(reply) }
        send(assistant.reply ?? (mac == nil ? ["s": "offline", "n": "Asistan", "x": "Mac'e ulaşılamadı. Mac açık ve aynı Wi-Fi'da mı?"]
            : ["s": "ready", "n": " ", "x": "Mikrofona bas ve söyle: Salon ışığını kapat."]))
    }

    func allowTalking() { Task { canTalk = await WatchDictation.askPermission() } }

    func test() {
        testing = true
        Task {
            let reply = await ClaudeLink.ask("status")
            result = reply.map { "✓ \($0["n"] as? String ?? "") · \($0["s"] as? String ?? "")" }
                ?? L("No answer from the Mac. Allow local network access and use the same Wi-Fi.", "Mac cevap vermedi. Yerel ağ iznini ver, aynı Wi-Fi'da olun.")
            if reply != nil {
                let code = await PhoneKey.publicKey.asyncPair()
                result += code.map { "\nSaatten onay açık · kod \($0)" } ?? "\nSaatten onay kapalı: Mac başka bir telefonla eşleşmiş."
            }
            testing = false
        }
    }

    func sections() -> AnyView { AnyView(ClaudeSection(feature: self)) }
}

// The voice assistant: sends a spoken sentence with the state of the home to the Mac, shows the answer and carries out what it asks for.
// Only actions of HomeCatalog and reminders are possible.
@MainActor
final class WatchAssistant {
    weak var home: HomeFeature?
    weak var weather: WeatherFeature?
    weak var host: WatchFeatureHost?

    private enum Phase { case idle, thinking(id: String, text: String, since: Date), acting(text: String), answer(text: String, say: String, at: Date) }
    private var phase: Phase = .idle
    // For questions like "and tomorrow?"
    private var past: [(q: String, a: String)] = []
    private var pastAt = Date.distantPast

    // Whether the watch rings for a question as soon as its app is opened
    var listensAtOnce: Bool {
        get { UserDefaults.standard.bool(forKey: "assistantListensAtOnce") }
        set { UserDefaults.standard.set(newValue, forKey: "assistantListensAtOnce") }
    }

    private var isWorking: Bool { switch phase { case .thinking, .acting: true; default: false } }
    var isThinking: Bool { if case .thinking = phase { true } else { false } }

    var reply: [String: Any]? {
        switch phase {
        case .idle: return nil
        case .thinking(_, let text, _), .acting(let text): return ["s": "running", "n": Self.cut(text, 90), "x": "Düşünüyorum..."]
        case .answer(let text, let say, let at): return Date().timeIntervalSince(at) < 180 ? ["s": "done", "n": Self.cut(text, 90), "x": say] : nil
        }
    }

    func clear() { phase = .idle }

    func ask(_ text: String, _ send: @escaping ([String: Any]) -> Void) async {
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        phase = .thinking(id: id, text: text, since: Date())
        if let reply { send(reply) }
        if Date().timeIntervalSince(pastAt) > 600 { past = [] }
        var devices = await home?.spokenList() ?? ""
        let waiting = reminders.map { "\($0.due.formatted(date: .omitted, time: .shortened)) \($0.text)" }.joined(separator: ", ")
        if !waiting.isEmpty { devices += "\nreminders | Kurulu hatırlatmalar | \(waiting) | clear=hepsini sil" }
        let body: [String: Any] = ["q": text, "home": devices, "weather": weather?.spoken ?? "", "past": past.map { ["q": $0.q, "a": $0.a] }]
        let time = String(Int(Date().timeIntervalSince1970))
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: .withoutEscapingSlashes).base64EncodedString(),
              let signature = PhoneKey.sign("claude-saat-assist-v1\n\(id)\n\(time)\n\(data)") else { return finish(text, "Soru imzalanamadı, gönderilmedi.", send) }
        guard isCurrent(id) else { return }
        guard let started = await ClaudeLink.ask("assist \(id) \(time) \(signature) \(data)") else { return finish(text, "Mac'e ulaşılamadı. Mac açık ve aynı Wi-Fi'da mı?", send) }
        if let problem = started["error"] as? String { return finish(text, problem == "unknown" ? "Mac'teki yardımcı eski, güncelle." : problem, send) }
        // iOS may end this early; the watch asks every few seconds and goes on from there
        while isCurrent(id), !Task.isCancelled {
            await advance(send)
            try? await Task.sleep(for: .milliseconds(600))
        }
    }

    // For Siri, which waits half a minute at most. A question given up on is dropped, so nothing happens at home afterwards
    func answer(to text: String, within seconds: Double) async -> String {
        if isWorking { return "Bir önceki soru sürüyor, birazdan yeniden dene." }
        clear()
        let work = Task { await ask(text) { _ in } }
        let end = Date().addingTimeInterval(seconds)
        while true {
            if case .answer(_, let say, _) = phase { return say.isEmpty ? "Tamam." : say }
            if Date() > end {
                if case .acting = phase { return "Komut gönderildi, sonucu henüz gelmedi." }
                clear()
                work.cancel()
                return "Cevap yetişmedi, evde bir şey yapılmadı. Yeniden dene."
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func isCurrent(_ id: String) -> Bool { if case .thinking(id, _, _) = phase { true } else { false } }

    // Fetches the answer if it is there and carries it out, once
    func advance(_ send: @escaping ([String: Any]) -> Void) async {
        guard case .thinking(let id, let text, let since) = phase else { return }
        let answer = await ClaudeLink.ask("heard " + id)
        guard isCurrent(id) else { return }   // cancelled, or another request was faster
        guard let answer, answer["wait"] == nil else {
            if Date().timeIntervalSince(since) > 75 { finish(text, "Cevap gelmedi, yeniden dene.", send) }
            return
        }
        if let problem = answer["error"] as? String {
            // Asked before the Mac had the question
            if Date().timeIntervalSince(since) > 15 { finish(text, problem, send) }
            return
        }
        phase = .acting(text: text)
        var say = answer["say"] as? String ?? ""
        var actions = (answer["do"] as? [[String]] ?? []).filter { $0.count == 2 }.map { (id: $0[0], action: $0[1]) }
        if actions.contains(where: { $0.id == "reminders" && $0.action == "clear" }) { clearReminders() }
        actions.removeAll { $0.id == "reminders" }
        if !actions.isEmpty {
            let failed = await home?.run(spoken: actions) ?? ["Ev bağlı değil."]
            if !failed.isEmpty { say = "Yapılamadı. " + failed.joined(separator: " ") }
        }
        for item in answer["remind"] as? [[String: Any]] ?? [] {
            guard let minutes = (item["minutes"] as? NSNumber)?.doubleValue, let what = item["text"] as? String else { continue }
            await remind(what, after: minutes)
        }
        guard case .acting = phase else { return }
        finish(text, say, send)
    }

    private func finish(_ text: String, _ say: String, _ send: ([String: Any]) -> Void) {
        phase = .answer(text: text, say: Self.cut(say, 620), at: Date())
        past = past.suffix(2) + [(text, say)]
        pastAt = Date()
        host?.log(.info, "Assistant: answered with \(say.count) characters")   // never the text itself
        if let reply { send(reply) }
    }

    private static func cut(_ text: String, _ bytes: Int) -> String {
        var text = text
        guard text.utf8.count > bytes else { return text }
        while text.utf8.count > bytes - 3 { text.removeLast() }
        return text + "..."
    }

    // MARK: Reminders

    private struct Reminder: Codable { let due: Date, text: String, id: String }
    // Read afresh each time: the assistant of Siri adds to the same list
    private var reminders: [Reminder] {
        get { UserDefaults.standard.data(forKey: "assistantReminders").flatMap { try? JSONDecoder().decode([Reminder].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "assistantReminders") }
    }

    @discardableResult
    static func askPermission() async -> Bool { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false }

    // The iPhone reminds on time by itself; the watch does so at its next sign of life after that
    private func remind(_ text: String, after minutes: Double) async {
        let reminder = Reminder(due: Date().addingTimeInterval(minutes * 60), text: text, id: UUID().uuidString)
        reminders.append(reminder)
        Task { try? await Task.sleep(for: .seconds(minutes * 60 + 0.5)); self.remindIfDue() }
        Task {
            guard await Self.askPermission() else { return }
            let content = UNMutableNotificationContent()
            content.title = "Hatırlatma"
            content.body = text
            content.sound = .default
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "assistant-" + reminder.id, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, reminder.due.timeIntervalSinceNow), repeats: false)))
        }
    }

    private func clearReminders() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: reminders.map { "assistant-" + $0.id })
        reminders = []
    }

    func remindIfDue() {
        guard !reminders.isEmpty, host?.isPaired == true else { return }
        let due = reminders.filter { $0.due <= Date() }
        guard !due.isEmpty else { return }
        reminders.removeAll { item in due.contains { $0.id == item.id } }
        for item in due { host?.notify(title: "Hatırlatma", text: item.text) }
    }
}

private struct ClaudeSection: View {
    @ObservedObject var feature: ClaudeFeature

    var body: some View {
        Section {
            Button(L("Test the Mac connection", "Mac bağlantısını dene")) { feature.test() }
                .disabled(feature.testing)
            if feature.testing { ProgressView() } else if !feature.result.isEmpty { Text(feature.result) }
            if feature.canTalk { Label("Saatten konuşma açık", systemImage: "mic.fill") }
            else { Button("Saatten konuşma iznini ver", systemImage: "mic") { feature.allowTalking() } }
            Button("Hatırlatma iznini ver", systemImage: "bell") { Task { await WatchAssistant.askPermission() } }
        } header: {
            Text("Claude")
        } footer: {
            Text("Konuşman yazıya çevrilir ve sen saatte Gönder'e basmadan Mac'e gitmez. Asistana sorduklarınla birlikte ev cihazlarının adları, durumları ve hava durumu Mac'teki Claude'a gider. Ses kaydı saklanmaz.")
        }
    }
}

private extension Optional where Wrapped == String {
    func asyncPair() async -> String? {
        guard let self else { return nil }
        return await ClaudeLink.ask("pair " + self)?["paired"] as? String
    }
}

// Signs approvals. The private key is made in this iPhone's Secure Enclave and cannot leave it
fileprivate enum PhoneKey {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "claude-approval", kSecAttrAccount as String: "key"]

    private static func load() -> SecureEnclave.P256.Signing.PrivateKey? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &found)
        if status == errSecSuccess { return (found as? Data).flatMap { try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: $0) } }
        guard status == errSecItemNotFound,
              let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil),
              let key = try? SecureEnclave.P256.Signing.PrivateKey(accessControl: access) else { return nil }
        let saved = SecItemAdd(query.merging([kSecValueData as String: key.dataRepresentation,
                                              kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil)
        return saved == errSecSuccess ? key : nil
    }

    static var publicKey: String? { load()?.publicKey.x963Representation.base64EncodedString() }
    static func sign(_ text: String) -> String? { (try? load()?.signature(for: Data(text.utf8)))?.rawRepresentation.base64EncodedString() }
}

enum ClaudeLink {
    private static let key = Bundle.main.url(forResource: "claude-link", withExtension: "key")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .map { Data($0.trimmingCharacters(in: .whitespacesAndNewlines).utf8) }

    // One request, one JSON line back; nil when the Mac does not answer in time
    static func ask(_ command: String) async -> [String: Any]? {
        guard let key else { return nil }
        let tls = NWProtocolTLS.Options(), sec = tls.securityProtocolOptions
        let psk = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("claude-saat".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(sec, psk as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(sec, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(sec, .TLSv12)
        let connection = NWConnection(to: .service(name: "ClaudeSaat", type: "_claudesaat._tcp", domain: "local.", interface: nil),
                                      using: NWParameters(tls: tls))
        let queue = DispatchQueue(label: "claude-link")
        let data: Data? = await withCheckedContinuation { continuation in
            var finished = false   // only touched on `queue`
            func finish(_ data: Data?) {
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: data)
            }
            func read(_ buffer: Data) {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, end, error in
                    let all = buffer + (data ?? Data())
                    if let i = all.firstIndex(of: 10) { finish(all[..<i]) }
                    else if end || error != nil || all.count > 8192 { finish(nil) }
                    else { read(all) }
                }
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: Data((command + "\n").utf8), completion: .idempotent)
                    read(Data())
                case .failed: finish(nil)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 8) { finish(nil) }
        }
        return data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}
