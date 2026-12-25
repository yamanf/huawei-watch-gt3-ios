import Foundation

// Turns the states of Home Assistant into the screens of the watch app "Ev", and a tap there into one fixed service call.
// Screen keys: "" the main menu, "g:<group>:<page>" a list, "d:<entity>" one device, "o:<entity>" its choices, "b:<device>" the buttons
// of a remote, "p:<entity or b:device>" a remote with arrows, "x:<panel>" up to nine large keys that all fit without scrolling,
// "w:<light or lamp>" a wheel of colours. A tap is "<entity>#<action>".
// Locks and alarms are left out on purpose: the watch has no way to ask who is wearing it.
struct HomeCatalog {
    struct Entity {
        let id: String
        var name: String, state: String
        var attributes: [String: Any] = [:]
        var device = "", entry = "", platform = ""
        var domain: String { String(id.prefix { $0 != "." }) }
        var gone: Bool { state == "unavailable" }
        var isOn: Bool { domain == "timer" ? state == "active" : !["off", "unavailable", "unknown", "standby", "idle"].contains(state) }
        func number(_ key: String) -> Double? { (attributes[key] as? NSNumber)?.doubleValue }
        func texts(_ key: String) -> [String] { attributes[key] as? [String] ?? [] }
    }
    struct Call { let service: String; let data: [String: Any]; var target: Double?; var hue: [Double]? }
    // How a row behaves on the watch
    enum Kind: Int { case still = 0, toggle, run, open, both, tile }
    struct Row { let ref: String, name: String, sub: String, kind: Kind, on: Bool; var icon = "", color = "" }

    static let domains: Set<String> = ["light", "switch", "climate", "media_player", "remote", "cover", "fan", "humidifier", "siren", "vacuum",
                                       "script", "scene", "button", "input_button", "input_boolean", "input_number", "number", "input_select",
                                       "select", "input_datetime", "automation", "timer"]
    static let groups: [(key: String, title: String)] = [("isik", "Işıklar"), ("perde", "Perde"), ("isitma", "Isıtma"), ("mod", "Modlar"),
                                                         ("proj", "Projeksiyon"), ("tv", "TV"), ("kumanda", "Kumandalar"), ("cihaz", "Cihazlar"),
                                                         ("oto", "Otomasyonlar"), ("ayar", "Ayarlar")]
    static let pageSize = 8
    // Hue and saturation. The first twelve are the outer circle of the wheel, clockwise from red at the top; then the soft ones inside
    static let colors: [[Double]] = (0..<12).map { [Double($0) * 30, 100] } + [[30, 40], [0, 0], [215, 25], [270, 45], [330, 45], [150, 45]]
    static let outer = 12
    // On the screen of a lamp itself: warm white, red, blue, purple
    private static let quick = [12, 0, 8, 9]

    let entities: [Entity]

    init(_ all: [Entity], hidden: Set<String> = []) {
        let known = Self.merged(all.filter { Self.domains.contains($0.domain) && $0.id.range(of: "^[a-z_]+\\.[a-z0-9_]+$", options: .regularExpression) != nil })
        // A helper button that only starts the script of the same name
        let scripts = Set(known.filter { $0.domain == "script" }.map(\.name))
        entities = known.filter { entity in
            if hidden.contains(entity.id) || (entity.domain == "input_button" && scripts.contains(entity.name)) { return false }
            if entity.domain == "remote" { return entity.id == Self.hub || Self.keys(of: entity) != nil }
            if entity.domain == "input_datetime" { return entity.attributes["has_time"] as? Bool == true && entity.attributes["has_date"] as? Bool != true }
            return true
        }.sorted {
            let a = Self.rank($0), b = Self.rank($1)
            let c = Self.place($0.name), d = Self.place($1.name)
            return a != b ? a < b : c != d ? c < d : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // A curtain reads up, stop, down; the number keys of a remote come after its other keys
    private static func place(_ name: String) -> Int {
        if let last = name.split(separator: " ").last, Int(last) != nil { return 9 }
        guard name.hasPrefix("Perde ") else { return 5 }
        return name.hasSuffix("Kaldır") ? 6 : name.hasSuffix("Durdur") ? 7 : name.hasSuffix("İndir") ? 8 : 5
    }

    private static func rank(_ entity: Entity) -> Int {
        let order = ["light", "climate", "cover", "media_player", "remote", "switch", "timer", "input_select", "script", "scene"]
        return (entity.gone ? 100 : 0) + (order.firstIndex(of: entity.domain) ?? 50)
    }

    // One device often reaches Home Assistant by two ways (cloud and local), with the same name or an addition in brackets.
    // It becomes one row, using the record that is reachable now
    static func merged(_ items: [Entity]) -> [Entity] {
        func plain(_ name: String) -> String { name.replacingOccurrences(of: " *\\([^()]*\\)$", with: "", options: .regularExpression) }
        let twins: Set<String> = ["light", "climate", "media_player", "remote", "switch", "cover"]
        func score(_ entity: Entity, _ name: String) -> Int {
            var points = entity.gone ? 0 : 100
            if entity.texts("hvac_modes").contains("heat") { points += 10 }
            if entity.platform == "tv" { points += 10 }
            return points + (entity.name == name ? 1 : 0)
        }
        let groups = Dictionary(grouping: items.filter { twins.contains($0.domain) }) { $0.domain + "/" + plain($0.name) }
        return items.filter { !twins.contains($0.domain) } + groups.values.flatMap { same -> [Entity] in
            let name = plain(same[0].name)
            let ways = Set(same.map(\.entry))
            // Records from the same integration, and "Oda (sol)" next to "Oda (sağ)", are different devices
            let oneDevice = ways.contains("") ? same.filter { $0.name == name }.count == 1 : ways.count == same.count && same.contains { $0.name == name }
            guard same.count > 1, oneDevice else { return same }
            var best = same.sorted { score($0, name) != score($1, name) ? score($0, name) > score($1, name) : $0.id < $1.id }[0]
            best.name = name
            return [best]
        }
    }

    // MARK: Groups

    static func isLamp(_ name: String) -> Bool {
        let text = name.lowercased(with: Locale(identifier: "tr_TR"))
        return ["ışı", "led", "lamba", "ampul", "light"].contains { word in
            word == "led" ? text.split(whereSeparator: { !$0.isLetter }).contains("led") : text.contains(word)
        }
    }

    static func group(of entity: Entity) -> String {
        if entity.id == hub { return "proj" }
        switch entity.domain {
        case "light": return "isik"
        case "climate": return "isitma"
        case "cover": return "perde"
        case "media_player", "remote": return "tv"
        case "automation": return "oto"
        case "switch": return isLamp(entity.name) ? "isik" : "cihaz"
        case "fan", "humidifier", "siren", "vacuum": return "cihaz"
        case "script", "scene", "input_button", "button", "timer":
            if isLamp(entity.device.isEmpty ? entity.name : entity.device) { return "isik" }
            if entity.domain == "button" { return "kumanda" }
            return entity.name.lowercased(with: Locale(identifier: "tr_TR")).contains("perde") ? "perde" : "mod"
        default: return "ayar"
        }
    }

    private func find(_ id: String) -> Entity? { entities.first { $0.id == id } }
    private func buttons(of device: String) -> [Entity] { entities.filter { $0.domain == "button" && $0.device == device } }

    private func rows(in group: String) -> [Row] {
        var devices: [String] = []
        var list: [Row] = []
        let own = Set(panels.flatMap { panel($0).compactMap { $0.script ? $0.ref.replacingOccurrences(of: "#r", with: "") : nil } })
        for entity in entities where Self.group(of: entity) == group {
            // These are on the panel of the lamp they belong to
            if group == "isik", own.contains(entity.id) { continue }
            if entity.id == Self.hub {
                list.append(Row(ref: "x:proj", name: "Projeksiyon", sub: "Aç, kapat, menü", kind: entity.gone ? .still : .open, on: false))
                continue
            }
            // The many buttons of one remote share a row
            if entity.domain == "button", !entity.device.isEmpty {
                if !devices.contains(entity.device) {
                    devices.append(entity.device)
                    let key = "b:" + entity.device, keys = panel(key)
                    list.append(Row(ref: keys.isEmpty ? key : "x:" + key, name: entity.device,
                                    sub: keys.contains { $0.script } ? "Aç, kapat, renk" : "\(buttons(of: entity.device).count) tuş", kind: .open, on: false))
                }
            } else { list.append(Self.row(entity)) }
        }
        // Lamps first, then the scripts for all of them, then what cannot be reached
        if group == "isik" { return list.filter { $0.kind != .run && $0.kind != .still } + list.filter { $0.kind == .run } + list.filter { $0.kind == .still } }
        return list
    }

    static func row(_ entity: Entity) -> Row {
        func make(_ sub: String, _ kind: Kind, _ ref: String? = nil) -> Row {
            Row(ref: ref ?? entity.id, name: entity.name, sub: entity.gone ? "Ulaşılamıyor" : sub, kind: entity.gone ? .still : kind, on: entity.isOn)
        }
        switch entity.domain {
        case "light":
            guard dims(entity) else { return make(entity.isOn ? "Açık" : "Kapalı", .toggle) }
            return make(entity.isOn ? percent(level(entity)).map { "%\($0)" } ?? "Açık" : "Kapalı", .both)
        case "climate": return make([entity.number("temperature").map { text($0) + "°" }, mode(entity.state)].compactMap { $0 }.joined(separator: " · "), .open, "d:" + entity.id)
        case "media_player": return make(playing(entity), .both)
        case "remote": return Row(ref: "p:" + entity.id, name: "Kumanda", sub: entity.gone ? "Ulaşılamıyor" : "Yön ve ses tuşları", kind: entity.gone ? .still : .open, on: false)
        case "cover": return make(["open": "Açık", "closed": "Kapalı", "opening": "Açılıyor", "closing": "Kapanıyor"][entity.state] ?? "", .open, "d:" + entity.id)
        case "vacuum": return make(entity.isOn ? "Çalışıyor" : "Bekliyor", .open, "d:" + entity.id)
        case "script": return make(entity.isOn ? "Çalışıyor" : "Başlat", .run)
        case "scene", "button", "input_button": return make("Başlat", .run)
        case "input_number", "number", "input_datetime", "input_select", "select":
            return make(["unknown", ""].contains(entity.state) ? "–" : value(entity), .open, "d:" + entity.id)
        case "timer": return make(entity.isOn ? "Sayıyor" : "Bekliyor", .toggle)
        default: return make(entity.isOn ? "Açık" : "Kapalı", .toggle)
        }
    }

    // MARK: Screens

    // The messages for one screen, each under the watch's limit of about 1 KB; nil if the screen no longer exists
    func screen(_ key: String) -> [[String: Any]]? {
        if key.isEmpty { return list(key, "Ev", inside, shortcuts + menu) }
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "g":
            let name = parts[1].split(separator: ":").map(String.init)
            guard let group = Self.groups.first(where: { $0.key == name[0] }) else { return nil }
            return paged(key: "g:" + group.key, group.title, rows(in: group.key), page: name.count > 1 ? Int(name[1]) ?? 0 : 0)
        case "b":
            let name = parts[1].split(separator: ":").map(String.init)
            let keys = buttons(of: name[0])
            guard !keys.isEmpty else { return nil }
            var rows = keys.map { Row(ref: $0.id, name: Self.short($0), sub: "", kind: $0.gone ? .still : .run, on: false) }
            if Self.pad(keys).keys.contains("up") { rows.insert(Row(ref: "p:b:" + name[0], name: "Kumanda", sub: "Yön ve ses tuşları", kind: .open, on: false), at: 0) }
            return paged(key: "b:" + name[0], name[0], rows, page: name.count > 1 ? Int(name[1]) ?? 0 : 0)
        case "p":
            if parts[1].hasPrefix("b:") {
                let device = String(parts[1].dropFirst(2))
                let keys = Self.pad(buttons(of: device))
                return keys.isEmpty ? nil : [["t": "home", "g": key, "k": "pad", "h": device, "a": keys.keys.sorted(), "m": "Menü"]]
            }
            guard let entity = find(parts[1]), let keys = Self.keys(of: entity) else { return nil }
            return [["t": "home", "g": key, "k": "pad", "h": entity.name, "a": keys.keys.sorted(), "m": "Ana"]]
        case "x":
            let keys = panel(parts[1])
            guard !keys.isEmpty else { return nil }
            let title = parts[1] == "perde" ? "Perde" : parts[1] == "proj" ? "Projeksiyon" : parts[1].hasPrefix("renk:") ? "Renk bul" : String(parts[1].dropFirst(2))
            return [["t": "home", "g": key, "k": "keys", "h": Self.cut(title, 40), "b": keys.map { [$0.ref, $0.name, $0.look] }]]
        case "w":
            func wheel(_ ref: String, _ outer: Int, _ now: String, _ colors: [[Any]]) -> [[String: Any]] {
                [["t": "home", "g": key, "k": "wheel", "e": ref, "n": outer, "v": now, "c": colors]]
            }
            if parts[1] == "lamp" {
                guard let hub = find(Self.hub), !hub.gone else { return nil }
                return wheel(hub.id + "#lamp:", Self.lampOuter, "", Self.lampColors.map { [$0.key, $0.look] })
            }
            guard let entity = find(parts[1]), !entity.gone, Self.colors(entity) else { return nil }
            return wheel(entity.id + "#c:", Self.outer, Self.tint(entity), Self.colors.enumerated().map { [$0.offset, Self.hex($0.element)] })
        case "o":
            guard let entity = find(parts[1]) else { return nil }
            return list(key, entity.name, "", choices(entity))
        case "d":
            guard let entity = find(parts[1]) else { return nil }
            return detail(key, entity)
        default: return nil
        }
    }

    private var inside: String {
        entities.first { $0.domain == "climate" && !$0.gone }.flatMap { $0.number("current_temperature") }.map { "İçeride \(Self.text($0))°" } ?? ""
    }

    // MARK: Shortcuts

    var hour = Calendar.current.component(.hour, from: Date())

    private func script(_ name: String) -> Entity? { entities.first { $0.domain == "script" && !$0.gone && $0.name == name } }
    // Home Assistant does not know whether a radio lamp or the film mode is on: whichever of the two scripts ran last tells.
    // The times are all in UTC and written the same way, so they compare as text
    private static func ran(_ script: Entity) -> String { script.attributes["last_triggered"] as? String ?? "" }
    private func pair(_ on: String, _ off: String) -> (on: Entity, off: Entity, isOn: Bool)? {
        guard let on = script(on), let off = script(off) else { return nil }
        return (on, off, Self.ran(on) > Self.ran(off))
    }

    // Large keys at the top of the main menu, each doing the opposite of what is the case now. "sub" is the screen a long press opens
    private var shortcuts: [Row] {
        var tiles: [Row] = []
        func add(_ ref: String, _ name: String, _ hold: String, _ icon: String, on: Bool = false, color: String = "") {
            tiles.append(Row(ref: ref, name: name, sub: screen(hold) == nil ? "" : hold, kind: .tile, on: on, icon: icon, color: color))
        }
        if let film = pair("Sinema Modu Aç", "Sinema Modu Kapat") {
            add((film.isOn ? film.off : film.on).id + "#r", film.isOn ? "Filmi kapat" : "Film modu", "g:mod", "film", on: film.isOn)
        }
        if let curtain = pair("Perde İndir", "Perde Kaldır") {
            add((curtain.isOn ? curtain.off : curtain.on).id + "#r", curtain.isOn ? "Perde kaldır" : "Perde indir", "x:perde", curtain.isOn ? "up" : "down", on: curtain.isOn)
        }
        if let light = entities.first(where: { $0.domain == "light" && !$0.gone }) {
            add(light.id + "#t", light.name, "d:" + light.id, "isik", on: light.isOn, color: Self.tint(light))
        }
        if let study = pair(Self.lamp + " Aç", Self.lamp + " Kapat") {
            add((study.isOn ? study.off : study.on).id + "#r", "Çalışma", "x:b:" + Self.lamp, "isik", on: study.isOn)
        }
        if let dark = script("Tüm Işıkları Kapat") { add(dark.id + "#r", "Hepsini kapat", "g:isik", "guc") }
        let morning = (5..<12).contains(hour)
        if let mood = script(morning ? "Günaydın" : "İyi Geceler") { add(mood.id + "#r", morning ? "Günaydın" : "İyi geceler", "g:mod", morning ? "gun" : "gece") }
        return tiles
    }

    private var menu: [Row] {
        Self.groups.compactMap { group in
            let rows = rows(in: group.key)
            guard !rows.isEmpty else { return nil }
            // One heating device needs no list of its own
            if rows.count == 1, rows[0].ref.hasPrefix("d:"), group.key == "isitma" {
                return Row(ref: rows[0].ref, name: rows[0].name, sub: rows[0].sub, kind: .open, on: rows[0].on, icon: group.key)
            }
            if group.key == "perde", !panel("perde").isEmpty {
                return Row(ref: "x:perde", name: group.title, sub: "Kaldır, indir", kind: .open, on: false, icon: group.key)
            }
            if rows.count == 1, rows[0].ref.hasPrefix("x:") {
                return Row(ref: rows[0].ref, name: rows[0].name, sub: rows[0].sub, kind: rows[0].kind, on: false, icon: group.key)
            }
            let on = rows.filter { $0.on && $0.kind != .run }.count
            let sub: String
            switch group.key {
            case "isik", "oto", "cihaz": sub = on > 0 ? "\(on) açık" : "Hepsi kapalı"
            case "tv": sub = rows.first { $0.on && $0.kind == .both }?.sub ?? "Kapalı"
            case "mod": sub = entities.first { $0.id == "input_select.ev_modu" }?.state ?? "\(rows.count) mod"
            case "perde": sub = "Aç, kapat"
            case "kumanda": sub = "\(rows.count) cihaz"
            default: sub = "\(rows.count) ayar"
            }
            return Row(ref: "g:" + group.key, name: group.title, sub: sub, kind: .open, on: on > 0, icon: group.key)
        }
    }

    private func detail(_ key: String, _ entity: Entity) -> [[String: Any]] {
        func dial(_ value: String, _ unit: String, _ sub: String, _ share: Double?, _ buttons: [(String, String, Bool)]) -> [[String: Any]] {
            let range = entity.gone ? nil : Self.range(entity)
            return [["t": "home", "g": key, "k": "dial", "h": Self.cut(entity.name, 40), "v": entity.gone ? "-" : value, "u": entity.gone ? "" : unit,
              "s": entity.gone ? "Ulaşılamıyor" : Self.cut(sub, 40), "c": entity.gone ? 0 : max(0, min(100, Int(((share ?? 0) * 100).rounded()))),
              "w": entity.isOn ? 1 : 0, "e": entity.id, "m": range.map { [$0.low, $0.high, $0.step, $0.now] } ?? [], "b": entity.gone ? [] : buttons.map { [$0.0, $0.1, $0.2 ? 1 : 0] as [Any] }]]
        }
        switch entity.domain {
        case "climate":
            let low = entity.number("min_temp") ?? 5, high = entity.number("max_temp") ?? 35, target = entity.number("temperature")
            let modes = entity.texts("hvac_modes")
            var buttons = modes.prefix(modes.count > 3 ? 2 : 3).map { (entity.id + "#m:" + $0, Self.mode($0), $0 == entity.state) }
            if modes.count > 3 { buttons.append(("o:" + entity.id, "Diğer", false)) }
            return dial(target.map(Self.text) ?? "-", "°", entity.number("current_temperature").map { "Şu an \(Self.text($0))°" } ?? "",
                        target.map { ($0 - low) / max(1, high - low) }, buttons)
        case "light":
            let level = Self.percent(Self.level(entity)) ?? (entity.isOn ? 100 : 0)
            var parts = dial("\(level)", "%", entity.isOn ? "Parlaklık" : "Kapalı", Double(level) / 100, [(entity.id + "#t", entity.isOn ? "Kapat" : "Aç", entity.isOn)])
            if Self.colors(entity), !entity.gone {
                parts[0]["r"] = Self.tint(entity)
                parts[0]["f"] = Self.quick.map { [$0, Self.hex(Self.colors[$0])] as [Any] }
            }
            return parts
        case "media_player":
            let level = entity.number("volume_level")
            let title = entity.attributes["media_title"] as? String ?? ""
            return dial(level.map { "\(Int(($0 * 100).rounded()))" } ?? "-", level == nil ? "" : "%", title.isEmpty ? Self.playing(entity) : title, level,
                        [(entity.id + "#prev", "Geri", false), (entity.id + "#play", entity.state == "playing" ? "Dur" : "Oynat", entity.state == "playing"),
                         (entity.id + "#next", "İleri", false)])
        case "input_number", "number":
            let value = Double(entity.state), low = entity.number("min") ?? 0, high = entity.number("max") ?? 100
            let unit = entity.attributes["unit_of_measurement"] as? String ?? ""
            let short = unit.hasPrefix("°") ? "°" : unit == "%" ? "%" : ""
            return dial(value.map(Self.text) ?? "-", short, short.isEmpty ? unit : "", value.map { ($0 - low) / max(0.001, high - low) }, [])
        case "input_datetime":
            let minutes = Self.minutes(entity.state)
            return dial(minutes.map(Self.clock) ?? "-", "", "Saat", minutes.map { Double($0) / 1440 }, [])
        default: return list(key, entity.name, Self.row(entity).sub, choices(entity))
        }
    }

    private func choices(_ entity: Entity) -> [Row] {
        guard !entity.gone else { return [] }
        func row(_ action: String, _ name: String, _ on: Bool = false) -> Row { Row(ref: entity.id + "#" + action, name: name, sub: "", kind: .run, on: on) }
        switch entity.domain {
        case "input_select", "select": return entity.texts("options").prefix(24).enumerated().map { row("s:\($0.offset)", $0.element, $0.element == entity.state) }
        case "climate": return entity.texts("hvac_modes").map { row("m:" + $0, Self.mode($0), $0 == entity.state) }
        case "cover": return [row("open", "Aç"), row("stop", "Durdur"), row("close", "Kapat")]
        case "vacuum": return [row("start", "Başlat"), row("pause", "Duraklat"), row("dock", "Eve gönder")]
        default: return []
        }
    }

    private func paged(key: String, _ title: String, _ rows: [Row], page: Int) -> [[String: Any]] {
        let last = max(0, (rows.count - 1) / Self.pageSize), page = max(0, min(page, last))
        var part = Array(rows.dropFirst(page * Self.pageSize).prefix(Self.pageSize))
        if page < last { part.append(Row(ref: "\(key):\(page + 1)", name: "Devamı", sub: "\(rows.count - (page + 1) * Self.pageSize) tane daha", kind: .open, on: false)) }
        return list(page == 0 ? key : "\(key):\(page)", title, last > 0 ? "\(page + 1)/\(last + 1)" : "", part)
    }

    private func list(_ key: String, _ title: String, _ sub: String, _ rows: [Row], limit: Int = 850) -> [[String: Any]] {
        var parts: [[[Any]]] = [[]]
        var size = 0
        for item in rows {
            var row: [Any] = [item.ref, Self.cut(item.name, 60), Self.cut(item.sub, 40), item.kind.rawValue, item.on ? 1 : 0]
            if !item.icon.isEmpty { row.append(item.icon) }
            if !item.color.isEmpty { row.append(item.color) }
            let bytes = ((try? JSONSerialization.data(withJSONObject: row, options: .withoutEscapingSlashes))?.count ?? 0) + 1
            if size + bytes > limit, !parts[parts.count - 1].isEmpty { parts.append([]); size = 0 }
            parts[parts.count - 1].append(row)
            size += bytes
        }
        return parts.enumerated().map { ["t": "home", "g": key, "k": "list", "h": Self.cut(title, 40), "s": sub, "p": $0.offset, "q": parts.count, "i": $0.element] }
    }

    // MARK: Taps

    // The service call for a tap; nil for anything that is not on one of the screens
    func call(_ ref: String) -> Call? {
        let parts = ref.split(separator: "#", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let action = parts[1]
        if parts[0].hasPrefix("p:b:") {
            guard let button = Self.pad(buttons(of: String(parts[0].dropFirst(4))))[action], !button.gone else { return nil }
            return Call(service: "button/press", data: ["entity_id": button.id])
        }
        let id = parts[0].hasPrefix("p:") ? String(parts[0].dropFirst(2)) : parts[0]
        guard let entity = find(id), !entity.gone else { return nil }
        func call(_ service: String, _ data: [String: Any] = [:], target: Double? = nil) -> Call {
            Call(service: service, data: data.merging(["entity_id": id]) { $1 }, target: target)
        }
        let kind = action.split(separator: ":", maxSplits: 1).map(String.init)
        let choice = kind.count == 2 ? kind[1] : ""
        switch (entity.domain, kind[0]) {
        case ("remote", "lamp") where id == Self.hub:
            guard let key = Int(choice), Self.lampKeys.contains(key) else { return nil }
            return call("remote/send_command", ["command": Self.radio(key)])
        case ("remote", _) where id == Self.hub:
            guard let key = Self.projector.first(where: { $0.key == action }) else { return nil }
            return call("remote/send_command", key.data.merging(["device": "projector"]) { $1 })
        case ("remote", _):
            guard let key = Self.keys(of: entity)?[action] else { return nil }
            return call("remote/send_command", ["command": key])
        case ("timer", "t"): return call(entity.isOn ? "timer/cancel" : "timer/start")
        case ("light", "t"), ("switch", "t"), ("media_player", "t"), ("fan", "t"), ("humidifier", "t"), ("siren", "t"), ("input_boolean", "t"), ("automation", "t"):
            return call(entity.domain + "/toggle")
        // turn_on returns at once; a script called by its own name answers only when it has finished
        case ("script", "r"), ("scene", "r"): return call(entity.domain + "/turn_on")
        case ("button", "r"), ("input_button", "r"): return call(entity.domain + "/press")
        case ("climate", "m"): return entity.texts("hvac_modes").contains(choice) ? call("climate/set_hvac_mode", ["hvac_mode": choice]) : nil
        case ("light", "c"):
            guard Self.colors(entity), let index = Int(choice), Self.colors.indices.contains(index) else { return nil }
            var paint = call("light/turn_on", ["hs_color": Self.colors[index]])
            paint.hue = Self.colors[index]
            return paint
        case ("input_select", "s"), ("select", "s"):
            let options = entity.texts("options")
            guard let index = Int(choice), options.indices.contains(index) else { return nil }
            return call(entity.domain + "/select_option", ["option": options[index]])
        case ("cover", "open"), ("cover", "stop"), ("cover", "close"): return call("cover/\(action)_cover")
        case ("vacuum", "start"), ("vacuum", "pause"): return call("vacuum/" + action)
        case ("vacuum", "dock"): return call("vacuum/return_to_base")
        case ("media_player", "play"): return call("media_player/media_play_pause")
        case ("media_player", "prev"): return call("media_player/media_previous_track")
        case ("media_player", "next"): return call("media_player/media_next_track")
        case (_, "v"): return Double(choice).flatMap { set(entity, $0) }
        case (_, "up"), (_, "down"): return step(entity, up: action == "up")
        default: return nil
        }
    }

    // What the crown of the watch can turn, and in which steps
    static func range(_ entity: Entity) -> (low: Double, high: Double, step: Double, now: Double)? {
        let found: (low: Double, high: Double, step: Double, now: Double)
        switch entity.domain {
        case "climate":
            guard let now = entity.number("temperature") else { return nil }
            found = (entity.number("min_temp") ?? 5, entity.number("max_temp") ?? 35, entity.number("target_temp_step") ?? 0.5, now)
        case "light":
            guard dims(entity) else { return nil }
            found = (0, 100, 1, Double(percent(level(entity)) ?? 0))
        case "media_player":
            guard let now = entity.number("volume_level") else { return nil }
            found = (0, 100, 1, (now * 100).rounded())
        case "input_number", "number":
            guard let now = Double(entity.state) else { return nil }
            found = (entity.number("min") ?? 0, entity.number("max") ?? 100, entity.number("step") ?? 1, now)
        case "input_datetime":
            guard let now = minutes(entity.state) else { return nil }
            found = (0, 1425, 15, Double(now))
        default: return nil
        }
        return found.high > found.low && found.step > 0 ? found : nil
    }

    // The value the crown was turned to, held inside the range of the device
    private func set(_ entity: Entity, _ value: Double) -> Call? {
        guard value.isFinite, let range = Self.range(entity) else { return nil }
        let steps = ((max(range.low, min(range.high, value)) - range.low) / range.step).rounded()
        let target = min(range.high, ((range.low + steps * range.step) * 1000).rounded() / 1000)
        func call(_ service: String, _ key: String, _ sent: Any, _ target: Double) -> Call {
            Call(service: service, data: ["entity_id": entity.id, key: sent], target: target)
        }
        switch entity.domain {
        case "climate": return call("climate/set_temperature", "temperature", target, target)
        // Turning down dims to 1 %; only the key turns the lamp off
        case "light": return call("light/turn_on", "brightness_pct", Int(max(1, target)), max(1, target))
        case "media_player": return call("media_player/volume_set", "volume_level", target / 100, target)
        case "input_datetime": return call("input_datetime/set_datetime", "time", Self.clock(Int(target)) + ":00", target)
        default: return call(entity.domain + "/set_value", "value", target, target)
        }
    }

    private func step(_ entity: Entity, up: Bool) -> Call? {
        func next(_ value: Double, by step: Double, _ low: Double, _ high: Double) -> Double {
            let moved = value + (up ? step : -step)
            return max(low, min(high, (moved / step).rounded() * step))
        }
        func call(_ service: String, _ key: String, _ sent: Any, _ target: Double) -> Call {
            Call(service: service, data: ["entity_id": entity.id, key: sent], target: target)
        }
        switch entity.domain {
        case "climate":
            guard let now = entity.number("temperature") else { return nil }
            let target = next(now, by: max(0.1, entity.number("target_temp_step") ?? 0.5), entity.number("min_temp") ?? 5, entity.number("max_temp") ?? 35)
            return call("climate/set_temperature", "temperature", target, target)
        case "light":
            guard Self.dims(entity) else { return nil }
            let target = next(Double(Self.percent(Self.level(entity)) ?? 0), by: 10, 1, 100)
            return call("light/turn_on", "brightness_pct", Int(target), target)
        case "media_player":
            guard let now = entity.number("volume_level") else {
                return Call(service: up ? "media_player/volume_up" : "media_player/volume_down", data: ["entity_id": entity.id])
            }
            let target = next((now * 100).rounded(), by: 5, 0, 100)
            return call("media_player/volume_set", "volume_level", target / 100, target)
        case "input_number", "number":
            guard let now = Double(entity.state) else { return nil }
            let low = entity.number("min") ?? 0, high = entity.number("max") ?? 100, step = max(0.001, entity.number("step") ?? 1)
            // Counted from the minimum, as Home Assistant does
            let target = max(low, min(high, low + ((now - low) / step + (up ? 1 : -1)).rounded() * step))
            return call(entity.domain + "/set_value", "value", target, target)
        case "input_datetime":
            guard let now = Self.minutes(entity.state) else { return nil }
            let target = ((now + (up ? 5 : -5)) + 1440) % 1440
            return call("input_datetime/set_datetime", "time", Self.clock(target) + ":00", Double(target))
        default: return nil
        }
    }

    // What Home Assistant will report a moment after the call, so that quick taps add up
    static func apply(_ target: Double, to entity: inout Entity) {
        switch entity.domain {
        case "climate": entity.attributes["temperature"] = target
        case "light": entity.attributes["brightness"] = target * 2.55; entity.state = "on"
        case "media_player": entity.attributes["volume_level"] = target / 100
        case "input_datetime": entity.state = clock(Int(target)) + ":00"
        default: entity.state = "\(target)"
        }
    }

    // MARK: Panels

    struct Key { let ref: String, name: String, look: String; var script = false }

    // The radio remote in the living room. Home Assistant does not list the keys it has learned; these are the ones on the user's own panel
    static let hub = "remote.rf_hub"
    private static let projector: [(key: String, name: String, look: String, data: [String: Any])] = [
        ("on", "Aç", "go", ["command": "power"]), ("off", "Kapat", "end", ["command": "power", "num_repeats": 2, "delay_secs": 2]),
        ("ok", "Tamam", "main", ["command": "ok"]), ("menu", "Menü", "", ["command": "menu"]), ("source", "Kaynak", "", ["command": "source"])]

    private var panels: [String] {
        Array(Set(entities.filter { $0.domain == "button" && !$0.device.isEmpty }.map { "b:" + $0.device }))
    }

    // The study lamp: its colour keys in Home Assistant go through a Tuya cloud plan that has ended, so they do nothing. The two scripts
    // that work send radio frames of 24 bits: a 16-bit address for the lamp (put yours in radio()) and one byte for the key (0x13 on, 0x0D off). The bytes of the other
    // keys are not known yet; the panel "Renk bul" sends the likely ones, so that the user can say which key does what.
    private static let lamp = "Lamba"
    private static let lampKeys = (0..<32).filter { $0 != 0x13 && $0 != 0x0D }
    // Seen on the lamp by the user
    private static let lampKnown: [(key: Int, name: String, look: String)] = [
        (1, "Parlat", ""), (21, "Patla 1", ""), (24, "Patla 2", "")
    ]
    // Its colours as the user saw them: the outer circle of the wheel, then the pale ones inside
    private static let lampColors: [(key: Int, look: String)] = [
        (2, "#E02B2B"), (3, "#F2C230"), (6, "#8EE08A"), (8, "#14A89A"), (11, "#5AAEF0"), (12, "#2F5FE0"), (14, "#1B2A7A"), (15, "#8A4FE0"), (17, "#6A23B8"),
        (20, "#F2F2F2"), (4, "#F7DC6F"), (5, "#FBF0A8"), (10, "#7CC8F5")
    ]
    private static let lampOuter = 9
    private static let lampEmpty: Set<Int> = [0, 7, 9]
    private static func lampKey(_ key: (key: Int, name: String, look: String)) -> Key { Key(ref: hub + "#lamp:\(key.key)", name: key.name, look: key.look) }

    private static var lampUnknown: [Int] { lampKeys.filter { key in !lampEmpty.contains(key) && !lampKnown.contains { $0.key == key } && !lampColors.contains { $0.key == key } } }

    static func radio(_ key: Int) -> String {
        let frame = 0x000000 | key
        var times = [10364]
        for bit in (0..<24).reversed() { times += frame >> bit & 1 == 1 ? [1033, 330] : [330, 1033] }
        times.append(330)
        let bytes = Data(times.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }).base64EncodedString()
        return "rf:" + Data("{\"num\":1,\"ver\":\"2\",\"study_feq\":\"433.02\",\"data0\":\"\(bytes)\",\"lv\":[0]}".utf8).base64EncodedString()
    }

    // Up to nine keys in reading order; empty when the group does not fit on one screen
    private func panel(_ name: String) -> [Key] {
        if name == "proj" {
            guard let hub = find(Self.hub), !hub.gone else { return [] }
            return Self.projector.map { Key(ref: Self.hub + "#" + $0.key, name: $0.name, look: $0.look) }
        }
        if name == "perde" {
            let all = entities.filter { Self.group(of: $0) == "perde" }
            guard (1...3).contains(all.count), all.allSatisfy({ $0.domain == "script" && !$0.gone && $0.name.hasPrefix("Perde ") }) else { return [] }
            return all.map { Key(ref: $0.id + "#r", name: String($0.name.dropFirst(6)), look: ["Kaldır": "up", "Durdur": "stop", "İndir": "down"][String($0.name.dropFirst(6))] ?? "") }
        }
        let hubWorks = find(Self.hub).map { !$0.gone } ?? false
        if name.hasPrefix("renk:") {
            guard hubWorks, let page = Int(name.dropFirst(5)), page >= 0, page * 8 < Self.lampUnknown.count else { return [] }
            var keys = Self.lampUnknown.dropFirst(page * 8).prefix(8).map { Key(ref: Self.hub + "#lamp:\($0)", name: "\($0)", look: "") }
            if (page + 1) * 8 < Self.lampUnknown.count { keys.append(Key(ref: "x:renk:\(page + 1)", name: "İleri", look: "main")) }
            return keys
        }
        guard name.hasPrefix("b:") else { return [] }
        let device = String(name.dropFirst(2))
        // Scripts named after the device ("Lamba Aç") do the same as its own keys, by radio and without the cloud
        let scripts = entities.filter { $0.domain == "script" && !$0.gone && $0.name.hasPrefix(device + " ") }
            .map { Key(ref: $0.id + "#r", name: String($0.name.dropFirst(device.count + 1)), look: "", script: true) }
        let buttons = buttons(of: device).filter { !$0.gone }.map { Key(ref: $0.id + "#r", name: Self.short($0), look: "") }
            .filter { button in !scripts.contains { $0.name == button.name } }
        if device == Self.lamp, hubWorks, !scripts.isEmpty {
            return scripts.map { Key(ref: $0.ref, name: $0.name, look: $0.name == "Aç" ? "go" : "end", script: true) }
                + [Self.lampKey(Self.lampKnown[0])] + Self.lampColors.filter { [20, 3].contains($0.key) }.map { Self.lampKey(($0.key, "", $0.look)) }
                + [Key(ref: "w:lamp", name: "", look: "pal")] + Self.lampKnown.dropFirst().map(Self.lampKey) + [Key(ref: "x:renk:0", name: "Diğer", look: "")]
        }
        let order = ["Aç", "Kapat", "Yukarı", "Durdur", "Aşağı", "Beyaz", "Kırmızı", "Yeşil", "Mavi", "Sarı", "Parlaklık -", "Parlaklık +"]
        let looks = ["Aç": "go", "Kapat": "end", "Beyaz": "w", "Kırmızı": "r", "Yeşil": "g", "Mavi": "b", "Sarı": "y"]
        let names = ["Parlaklık -": "Kıs", "Parlaklık +": "Parlat", "Fan hızı": "Fan"]
        let keys = (scripts + buttons).sorted { (order.firstIndex(of: $0.name) ?? 99, $0.name) < (order.firstIndex(of: $1.name) ?? 99, $1.name) }
            .map { Key(ref: $0.ref, name: names[$0.name] ?? $0.name, look: looks[$0.name] ?? "", script: $0.script) }
        return keys.count <= 9 && keys.allSatisfy { $0.name.count <= 7 } ? keys : []
    }

    // MARK: Remotes

    static func keys(of remote: Entity) -> [String: String]? {
        switch remote.platform {
        case "tv": return ["up": "DPAD_UP", "down": "DPAD_DOWN", "left": "DPAD_LEFT", "right": "DPAD_RIGHT", "ok": "DPAD_CENTER", "back": "BACK",
                           "menu": "HOME", "vup": "VOLUME_UP", "vdown": "VOLUME_DOWN", "power": "POWER"]
        case "atv": return ["up": "up", "down": "down", "left": "left", "right": "right", "ok": "select", "back": "menu",
                            "menu": "home", "vup": "volume_up", "vdown": "volume_down"]
        default: return nil
        }
    }

    // A remote made of separate button entities: found by their usual English names
    static func pad(_ buttons: [Entity]) -> [String: Entity] {
        let names = ["up": ["navigate up", "up"], "down": ["navigate down", "down"], "left": ["navigate left", "left"], "right": ["navigate right", "right"],
                     "ok": ["ok"], "back": ["back"], "menu": ["menu"], "vup": ["volume up"], "vdown": ["volume down"], "power": ["on/off", "power"]]
        var found: [String: Entity] = [:]
        for (key, options) in names {
            for option in options where found[key] == nil { found[key] = buttons.first { bare($0).lowercased() == option } }
        }
        return found["up"] == nil ? [:] : found
    }

    private static func bare(_ button: Entity) -> String {
        guard !button.device.isEmpty, button.name.hasPrefix(button.device + " ") else { return button.name }
        return String(button.name.dropFirst(button.device.count + 1))
    }

    private static func short(_ button: Entity) -> String {
        let name = bare(button).replacingOccurrences(of: "_", with: " ")
        let turkish = ["on/off": "Aç / kapat", "power on": "Aç", "power off": "Kapat", "on": "Aç", "off": "Kapat", "ok": "Tamam", "back": "Geri", "exit": "Çıkış",
                       "menu": "Menü", "stop": "Durdur", "rise": "Yukarı", "fall": "Aşağı", "mute": "Sessiz", "input": "Kaynak", "info": "Bilgi", "sound": "Ses",
                       "volume up": "Ses +", "volume down": "Ses -", "channel up": "Kanal +", "channel down": "Kanal -", "navigate up": "Yön yukarı",
                       "navigate down": "Yön aşağı", "navigate left": "Yön sol", "navigate right": "Yön sağ", "zoom up": "Yakınlaştır +", "zoom down": "Yakınlaştır -",
                       "zoom": "Yakınlaştır", "freeze": "Dondur", "auto focus": "Otomatik odak", "screen size": "Ekran boyutu", "signal": "Sinyal", "turn": "Döndür",
                       "page up": "Sayfa yukarı", "screen close": "Ekranı kapat", "keystone": "Köşe düzeltme", "fan speed": "Fan hızı", "still": "Durağan",
                       "photography": "Fotoğraf", "usb": "USB", "light-": "Parlaklık -", "light+": "Parlaklık +",
                       "r": "Kırmızı", "g": "Yeşil", "b": "Mavi", "w": "Beyaz", "y": "Sarı"]
        return turkish[name.lowercased()] ?? name
    }

    // MARK: Texts

    static func dims(_ light: Entity) -> Bool { light.texts("supported_color_modes").contains { !["onoff", "unknown"].contains($0) } }
    static func colors(_ light: Entity) -> Bool { light.texts("supported_color_modes").contains { ["hs", "rgb", "rgbw", "rgbww", "xy"].contains($0) } }
    // The colour a lamp shows now, "" when it is off or has none
    static func tint(_ light: Entity) -> String {
        guard light.isOn, let color = light.attributes["hs_color"] as? [NSNumber], color.count == 2 else { return "" }
        return hex(color.map(\.doubleValue))
    }
    static func hex(_ color: [Double]) -> String {
        let sector = color[0] / 60, share = color[1] / 100
        func part(_ n: Double) -> Int {
            let k = (n + sector).truncatingRemainder(dividingBy: 6)
            return Int((255 * (1 - share * max(0, min(k, 4 - k, 1)))).rounded())
        }
        return String(format: "#%02X%02X%02X", part(5), part(3), part(1))
    }
    private static func level(_ light: Entity) -> Double? { light.isOn ? light.number("brightness") : nil }
    private static func percent(_ level: Double?) -> Int? { level.map { max(1, Int(($0 / 2.55).rounded())) } }

    static func text(_ number: Double) -> String {
        let rounded = (number * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded).replacingOccurrences(of: ".", with: ",")
    }

    private static func value(_ entity: Entity) -> String {
        if let number = Double(entity.state) {
            let unit = entity.attributes["unit_of_measurement"] as? String ?? ""
            return unit == "%" ? "%" + text(number) : text(number) + (unit.hasPrefix("°") ? "°" : unit.isEmpty ? "" : " " + unit)
        }
        return minutes(entity.state).map(clock) ?? entity.state
    }

    private static func minutes(_ time: String) -> Int? {
        let parts = time.split(separator: ":").map { Int($0) }
        guard parts.count >= 2, let hour = parts[0], let minute = parts[1], (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    private static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    private static func mode(_ mode: String) -> String {
        ["off": "Kapalı", "heat": "Isıtma", "cool": "Soğuk", "heat_cool": "Açık", "auto": "Oto", "dry": "Nem al", "fan_only": "Fan"][mode] ?? mode
    }

    private static func playing(_ player: Entity) -> String {
        ["playing": "Oynuyor", "paused": "Duraklatıldı", "idle": "Boşta", "off": "Kapalı", "standby": "Kapalı", "on": "Açık", "buffering": "Yükleniyor"][player.state] ?? "Bilinmiyor"
    }

    // Shortened by bytes: the watch limits the size of a message, not its length
    private static func cut(_ text: String, _ bytes: Int) -> String {
        var text = text
        while text.utf8.count > bytes { text.removeLast() }
        return text
    }
}

// MARK: Spoken commands

// What the assistant may do at home: only what the screens above offer too, so no locks and no alarms.
// It is told the devices as lines "id | name | state | actions" and answers with an id and one of these actions
extension HomeCatalog {
    private static let switched: Set<String> = ["light", "switch", "media_player", "fan", "humidifier", "siren", "input_boolean", "automation"]
    private static let lampNames = [2: "kırmızı", 3: "sarı", 6: "açık yeşil", 8: "turkuaz", 11: "açık mavi", 12: "mavi", 14: "lacivert", 15: "mor", 17: "koyu mor",
                                    20: "beyaz", 4: "açık sarı", 5: "krem"]

    var spokenList: String {
        entities.filter { !$0.gone }.compactMap { entity -> String? in
            var name = entity.name, state = Self.row(entity).sub, actions: [String] = []
            if Self.switched.contains(entity.domain) { actions = ["on", "off"] }
            if let range = Self.range(entity), entity.domain != "input_datetime" { actions.append("set:\(Self.text(range.low))..\(Self.text(range.high))") }
            switch entity.domain {
            case "remote":
                guard entity.id == Self.hub else { return nil }
                name = "Projeksiyon ve \(Self.lamp) rengi"; state = ""
                actions = Self.projector.map { "\($0.key)=projeksiyon \($0.name)" } + Self.lampNames.sorted { $0.key < $1.key }.map { "lamp:\($0.key)=ışık \($0.value)" }
            case "light": if Self.colors(entity) { actions.append("color:0..\(Self.colors.count - 1)") }
            case "climate":
                state += entity.number("current_temperature").map { ", oda \(Self.text($0))°" } ?? ""
                actions += entity.texts("hvac_modes").map { "m:" + $0 }
            case "media_player": actions += ["play", "next", "prev"]
            case "cover": actions = ["open", "stop", "close"]
            case "vacuum": actions = ["start", "pause", "dock"]
            case "script", "scene": state = ""; actions = ["r"]
            case "input_select", "select": actions = entity.texts("options").prefix(24).enumerated().map { "s:\($0.offset)=\($0.element)" }
            case "timer": actions = ["on", "off"]
            // Only passes the press of a dashboard button on
            case "automation": if name.hasSuffix(" düğmesi") { return nil }
            case "input_button": state = ""; actions = ["r"]
            // Keys that go through a cloud plan that has ended; the curtain and the projector have working ones above
            case "button": return nil
            default: break
            }
            return actions.isEmpty ? nil : [entity.id, name, state, actions.joined(separator: " ")].joined(separator: " | ")
        }.joined(separator: "\n")
    }

    func spokenCall(_ id: String, _ action: String) -> Call? {
        guard let entity = find(id), !entity.gone else { return nil }
        // Said is said: "on" never turns something off, unlike a tap
        if action == "on" || action == "off" {
            if entity.domain == "timer" { return Call(service: action == "on" ? "timer/start" : "timer/cancel", data: ["entity_id": id]) }
            if Self.switched.contains(entity.domain) { return Call(service: "\(entity.domain)/turn_\(action)", data: ["entity_id": id]) }
        }
        // Only the hub knows "on" and "off" as keys; a toggle is never taken from speech
        guard action != "t" else { return nil }
        if entity.domain == "light", action == "set:0" { return Call(service: "light/turn_off", data: ["entity_id": id]) }
        for (word, short) in [("set:", "v:"), ("color:", "c:")] where action.hasPrefix(word) { return call(id + "#" + short + action.dropFirst(word.count)) }
        return call(id + "#" + action)
    }

    func spokenName(_ id: String) -> String { id == Self.hub ? "Projeksiyon ya da çalışma ışığı" : find(id)?.name ?? "Cihaz" }
}
