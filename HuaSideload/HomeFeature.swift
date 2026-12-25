import Foundation
import Security
import SwiftUI

// Phone side of the watch app "Ev": controls the devices of Home Assistant.
// The access key is kept in this iPhone's keychain and is sent only to the address entered here.
@MainActor
final class HomeFeature: ObservableObject, WatchFeature {
    private weak var host: WatchFeatureHost?
    @Published var address: String { didSet { UserDefaults.standard.set(address, forKey: "homeAddress") } }
    @Published private(set) var hasKey = HomeKey.load() != nil
    @Published private(set) var catalog = HomeCatalog([])
    @Published private(set) var hidden: Set<String>
    @Published private(set) var status = ""
    @Published private(set) var busy = false

    var watchPackages: [String] { ["com.example.huasideload.home"] }

    init() {
        address = UserDefaults.standard.string(forKey: "homeAddress") ?? "http://homeassistant.local:8123"
        hidden = Set(UserDefaults.standard.stringArray(forKey: "homeHidden") ?? [])
        // Known from the last time, so that the watch gets an answer before Home Assistant does
        if hasKey { catalog = HomeCatalog(HomeStore.load()) }
    }

    func attach(to host: WatchFeatureHost) {
        self.host = host
        // Known before the watch asks for the first time
        guard hasKey, let client = try? HomeAssistantClient(address: address, key: HomeKey.load() ?? "") else { return }
        Task { try? await self.load(client) }
    }

    // Testing from a Mac: HUASIDELOAD_HOME="light.name#t;light.name#up" runs these taps as if they came from the watch and
    // logs what the watch would show for the device before and after each
    private static var tapsFromMacDone = false
    func watchPaired() {
        guard let taps = ProcessInfo.processInfo.environment["HUASIDELOAD_HOME"], !Self.tapsFromMacDone else { return }
        Self.tapsFromMacDone = true
        Task {
            @MainActor func show(_ id: String, _ after: String) {
                let rows = HomeCatalog.groups.flatMap { group in (0..<9).flatMap { self.shown.screen("g:\(group.key):\($0)") ?? [] } }
                    .flatMap { $0["i"] as? [[Any]] ?? $0["r"] as? [[Any]] ?? [] }.filter { "\($0)".contains(id) }.prefix(1)
                let dial = self.shown.screen("d:" + id)?.first
                self.host?.log(.info, "Mac: home \(after): row \(rows.first.map { "\($0)" } ?? "none"), dial \(dial?["v"] ?? "-")\(dial?["u"] ?? "") \(dial?["s"] ?? "")")
            }
            do {
                let client = try HomeAssistantClient(address: address, key: HomeKey.load() ?? "")
                try await load(client)
                let taps = taps.split(separator: ";").map(String.init)
                if let first = taps.first { show(String(first.prefix { $0 != "#" }), "start") }
                for tap in taps {
                    guard let call = shown.call(tap) else { host?.log(.error, "Mac: home \(tap): cannot be reached"); continue }
                    let start = Date()
                    try await client.run(call)
                    let time = Int(Date().timeIntervalSince(start) * 1000)
                    try await Task.sleep(for: .seconds(3))
                    try await load(client)
                    show(String(tap.prefix { $0 != "#" }), "\(tap) (\(time) ms)")
                }
                host?.log(.info, "Mac: home done")
            } catch { host?.log(.error, "Mac: home failed: \(Self.describe(error))") }
        }
    }

    // Requests are answered one after the other, so quick taps on + add up
    private var last: Task<Void, Never>?
    private var origins: [String: HomeAssistantClient.Origin] = [:]
    private var originsAt = Date.distantPast
    private var loadedAt = Date.distantPast
    // Values just set, until Home Assistant reports them itself
    private var targets: [String: (value: Double, at: Date)] = [:]

    private var hues: [String: (value: [Double], at: Date)] = [:]
    // Colours are tried one after another and the crown passes many values: only the last of those still waiting is sent
    private var paints = 0

    private var shown: HomeCatalog {
        HomeCatalog(catalog.entities.map { entity in
            var entity = entity
            if let hue = hues[entity.id], Date().timeIntervalSince(hue.at) < 4 { entity.attributes["hs_color"] = hue.value; entity.state = "on" }
            guard let target = targets[entity.id], Date().timeIntervalSince(target.at) < 4 else { return entity }
            HomeCatalog.apply(target.value, to: &entity)
            return entity
        }, hidden: hidden)
    }

    private var savedAt = Date.distantPast
    private var loads = 0
    private var applied = 0

    private func load(_ client: HomeAssistantClient) async throws {
        loads += 1
        let number = loads, start = Date()
        if origins.isEmpty {
            async let first = try? client.origins()
            let entities = try await client.states()
            if let new = await first { origins = new; originsAt = Date() }
            apply(entities, number)
        } else {
            // Which device belongs where changes rarely: nobody waits for it
            if start.timeIntervalSince(originsAt) > 600 {
                originsAt = start
                Task { if let new = try? await client.origins() { origins = new } }
            }
            apply(try await client.states(), number)
        }
        host?.log(.info, "Home: loaded in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    }

    // Loads may overlap; an older one must not replace a newer one
    private func apply(_ entities: [HomeCatalog.Entity], _ number: Int) {
        guard number > applied else { return }
        applied = number
        catalog = HomeCatalog(entities.compactMap { entity in
            guard let origin = origins[entity.id] else { return entity }
            var entity = entity
            entity.device = origin.device; entity.entry = origin.entry; entity.platform = origin.platform
            return origin.hidden ? nil : entity
        })
        loadedAt = Date()
        if loadedAt.timeIntervalSince(savedAt) > 300 {
            savedAt = loadedAt
            HomeStore.save(catalog.entities)
        }
    }

    func handle(_ message: [String: Any], from package: String) async -> Bool {
        guard message["t"] as? String == "home", let bridge = host?.bridge(for: package) else { return false }
        // How long the watch took, only for the log
        if let times = message["d"] as? String {
            note("watch " + times.prefix(200), always: true)
            return true
        }
        guard let screen = message["g"] as? String else {
            bridge.send(["t": "home", "x": "Ev'in yeni sürümünü telefondan yükle."])
            return true
        }
        let tap = message["e"] as? String
        current = screen
        let paint = tap.map { $0.contains("#c:") || $0.contains("#v:") || screen.hasPrefix("w:") } ?? false
        if paint { paints += 1 }
        let turn = paints
        host?.inBackground("home") {
            guard let tap else { return await self.answer(screen, bridge) }
            let previous = self.last
            let task = Task { @MainActor in
                await previous?.value
                if paint, turn != self.paints { return false }
                return await self.run(tap, on: screen, bridge)
            }
            self.last = Task { _ = await task.value }
            guard await task.value else { return }
            // Devices report their new state a moment later; the next tap does not wait for this
            try? await Task.sleep(for: .milliseconds(700))
            await self.refresh(screen, bridge, unless: nil)
        }
        return true
    }

    // The screen the watch showed last; answers for others would only keep the connection busy
    private var current = ""
    // The screen of the last tap: what is known about it is outdated until the next load
    private var touched: (screen: String, at: Date)?

    // What is known goes out at once; fresh values follow only if they differ
    private func answer(_ screen: String, _ bridge: WatchAppBridge) async {
        let age = Date().timeIntervalSince(loadedAt)
        let outdated = touched.map { $0.screen == screen && $0.at > loadedAt } ?? false
        guard !catalog.entities.isEmpty, !outdated else { return await refresh(screen, bridge, unless: nil) }
        let sent = send(screen, bridge)
        if age > 3 { await refresh(screen, bridge, unless: sent, quiet: age < 30) }
    }

    private func refresh(_ screen: String, _ bridge: WatchAppBridge, unless sent: Data?, quiet: Bool = false) async {
        do {
            try await load(HomeAssistantClient(address: address, key: HomeKey.load() ?? ""))
            if screen == current, sent == nil || content(screen) != sent { send(screen, bridge) }
        } catch {
            note("failed: \(Self.describe(error))")
            if screen == current, !quiet { bridge.send(["t": "home", "g": screen, "x": Self.describe(error)]) }
        }
    }

    // True when the screen has to be shown again afterwards
    private func run(_ tap: String, on screen: String, _ bridge: WatchAppBridge) async -> Bool {
        do {
            let client = try HomeAssistantClient(address: address, key: HomeKey.load() ?? "")
            if Date().timeIntervalSince(loadedAt) > 60 { try await load(client) }
            guard let call = shown.call(tap) else { throw HomeAssistantClient.Failure.gone }
            if let target = call.target {
                // The new value shows on the watch at once
                targets[String(tap.prefix { $0 != "#" })] = (target, Date())
                send(screen, bridge)
            }
            if let hue = call.hue {
                hues[String(tap.prefix { $0 != "#" })] = (hue, Date())
                if !screen.hasPrefix("w:") { send(screen, bridge) }
            }
            do { try await client.run(call) } catch {
                targets = [:]; hues = [:]
                throw error
            }
            touched = (screen, Date())
            note("ran \(call.service)" + (tap.contains("#lamp:") ? " " + tap.suffix(8) : ""), always: true)
            return !(screen.hasPrefix("p:") || screen.hasPrefix("x:") || screen.hasPrefix("w:") || call.target != nil || call.hue != nil)
        } catch {
            bridge.send(["t": "home", "g": screen, "x": Self.describe(error)])
            note("failed: \(Self.describe(error))")
            return false
        }
    }

    // MARK: Spoken commands

    // The devices as the assistant is told them; what is known already when Home Assistant cannot be reached
    func spokenList() async -> String {
        if hasKey, Date().timeIntervalSince(loadedAt) > 5 { try? await load(HomeAssistantClient(address: address, key: HomeKey.load() ?? "")) }
        return shown.spokenList
    }

    // Runs what the assistant asked for, one after the other; returns what did not work
    func run(spoken actions: [(id: String, action: String)]) async -> [String] {
        var failed: [String] = []
        for (id, action) in actions {
            do {
                guard let call = shown.spokenCall(id, action) else { throw HomeAssistantClient.Failure.gone }
                try await HomeAssistantClient(address: address, key: HomeKey.load() ?? "").run(call)
                note("assistant ran \(call.service)", always: true)
            } catch {
                failed.append("\(shown.spokenName(id)): \(Self.describe(error))")
                note("assistant failed: \(Self.describe(error))", always: true)
            }
        }
        loadedAt = .distantPast   // the next screen shows the new state
        return failed
    }

    private func content(_ screen: String) -> Data? {
        shown.screen(screen).flatMap { try? JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) }
    }

    @discardableResult
    private func send(_ screen: String, _ bridge: WatchAppBridge) -> Data? {
        let catalog = shown
        guard let parts = catalog.screen(screen) else {
            bridge.send(["t": "home", "g": screen, "x": "Bu cihaz artık yok."])
            return nil
        }
        for part in parts { bridge.send(part) }
        note("sent \(screen.isEmpty ? "menu" : screen), \(catalog.entities.count) devices")
        return content(screen)
    }

    // Logged once per change: the watch asks every few seconds
    private var lastNote = ""
    private func note(_ text: String, always: Bool = false) {
        guard always || text != lastNote else { return }
        lastNote = text
        host?.log(.info, "Home: " + text)
    }

    func setHidden(_ id: String, _ hide: Bool) {
        if hide { hidden.insert(id) } else { hidden.remove(id) }
        UserDefaults.standard.set(Array(hidden), forKey: "homeHidden")
    }

    func saveKey(_ key: String) {
        let key = HomeAssistantClient.cleaned(key)
        // A wrong text is not stored, so the field stays open for the right one
        guard HomeAssistantClient.looksWhole(key) else {
            status = "Bu bir erişim anahtarına benzemiyor (\(key.count) karakter). Anahtar yaklaşık 180 karakterdir ve içinde iki nokta vardır."
            note("pasted text is not a key, \(key.count) characters")
            return
        }
        hasKey = HomeKey.save(key)
        if hasKey { refresh() } else { status = L("The key could not be saved.", "Anahtar kaydedilemedi.") }
    }

    func removeKey() {
        HomeKey.remove()
        hasKey = false
        catalog = HomeCatalog([])
        HomeStore.clear()
        savedAt = .distantPast
        status = ""
    }

    func refresh() {
        busy = true
        Task {
            do {
                origins = [:]
                try await load(HomeAssistantClient(address: address, key: HomeKey.load() ?? ""))
                status = "✓ \(catalog.entities.count) cihaz ve ayar"
            } catch { status = Self.describe(error) }
            note("phone check: \(status)")
            busy = false
        }
    }

    static func describe(_ error: Error) -> String {
        switch error as? HomeAssistantClient.Failure {
        case .address: "Home Assistant adresi geçersiz."
        case .noKey: "Anahtar girilmemiş. Telefonda HuaSideload'a yapıştır."
        case .badKey: "Kayıtlı anahtar eksik ya da yanlış metin. Yeniden kopyala."
        case .rejected: "Home Assistant bu anahtarı tanımadı. Yenisini oluştur."
        case .blocked: "Home Assistant bu telefonu engelledi (403)."
        case .gone: "Bu cihaza şu an ulaşılamıyor."
        case .server(let code): "Home Assistant hata verdi (\(code))."
        default: "Home Assistant'a ulaşılamadı. Telefon ev Wi-Fi'ında mı?"
        }
    }

    func sections() -> AnyView { AnyView(HomeSection(feature: self)) }
}

private struct HomeSection: View {
    @ObservedObject var feature: HomeFeature
    @State private var key = ""

    var body: some View {
        Section {
            TextField("http://homeassistant.local:8123", text: $feature.address)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            if feature.hasKey {
                Button("Cihazları getir") { feature.refresh() }.disabled(feature.busy)
                Button("Anahtarı sil", role: .destructive) { feature.removeKey() }
            } else {
                SecureField("Erişim anahtarını yapıştır", text: $key)
                Button("Kaydet ve dene") { feature.saveKey(key); key = "" }.disabled(key.isEmpty)
            }
            if feature.busy { ProgressView() } else if !feature.status.isEmpty { Text(feature.status) }
            ForEach(HomeCatalog.groups, id: \.key) { group in
                let items = feature.catalog.entities.filter { HomeCatalog.group(of: $0) == group.key }
                if !items.isEmpty {
                    DisclosureGroup("\(group.title) (\(items.count))") {
                        ForEach(items, id: \.id) { item in
                            Toggle(item.name, isOn: Binding(get: { !feature.hidden.contains(item.id) }, set: { feature.setHidden(item.id, !$0) }))
                        }
                    }
                }
            }
        } header: {
            Text("Home Assistant")
        } footer: {
            Text("Açık olanlar saatte Ev uygulamasında görünür. Anahtar yalnızca bu iPhone'da saklanır.")
        }
    }
}

enum HomeKey {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "home-assistant", kSecAttrAccount as String: "key"]

    static func load() -> String? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // Readable while the phone is locked, so the watch works then too; never leaves this device
    static func save(_ key: String) -> Bool {
        guard !key.isEmpty else { return false }
        remove()
        return SecItemAdd(query.merging([kSecValueData as String: Data(key.utf8),
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    static func remove() { SecItemDelete(query as CFDictionary) }
}

// The devices as last seen, in a file of this app only
private enum HomeStore {
    private static var url: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("home-devices.json")
    }

    static func save(_ entities: [HomeCatalog.Entity]) {
        guard let url else { return }
        let list = entities.map { ["i": $0.id, "n": $0.name, "s": $0.state, "a": $0.attributes, "d": $0.device, "e": $0.entry, "p": $0.platform] as [String: Any] }
        guard JSONSerialization.isValidJSONObject(list), let data = try? JSONSerialization.data(withJSONObject: list) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func load() -> [HomeCatalog.Entity] {
        guard let url, let data = try? Data(contentsOf: url), let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list.compactMap { row in
            guard let id = row["i"] as? String else { return nil }
            var entity = HomeCatalog.Entity(id: id, name: row["n"] as? String ?? id, state: row["s"] as? String ?? "", attributes: row["a"] as? [String: Any] ?? [:])
            entity.device = row["d"] as? String ?? ""; entity.entry = row["e"] as? String ?? ""; entity.platform = row["p"] as? String ?? ""
            return entity
        }
    }

    static func clear() { if let url { try? FileManager.default.removeItem(at: url) } }
}
