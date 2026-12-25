// Approving one step from the watch. The PermissionRequest hook (claude-saat --hook) waits for an answer that carries
// a signature made on the iPhone. The Mac only has the public key, so nothing on the Mac can produce an approval.
import CryptoKit
import Foundation

#if TESTING
let base = URL(fileURLWithPath: "/private/tmp/claude-saat-test")
#else
let base = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/ClaudeSaat")
#endif
let askDir = base.appending(path: "ask"), phoneKeyFile = base.appending(path: "phone.pub")
let hookLimit = 540.0

struct Ask: Codable { let id, title, text: String; let pid: Int32; let at: Double }

func phoneKey() -> P256.Signing.PublicKey? {
    (try? String(contentsOf: phoneKeyFile, encoding: .utf8)).flatMap { Data(base64Encoded: $0) }
        .flatMap { try? P256.Signing.PublicKey(x963Representation: $0) }
}

func fingerprint(_ key: P256.Signing.PublicKey) -> String {
    SHA256.hash(data: key.x963Representation).prefix(3).map { String(format: "%02X", $0) }.joined()
}

// The signature covers the text the watch showed, so a yes counts only for that text
func isSigned(_ ask: Ask, answer: String, signature: String) -> Bool {
    guard let key = phoneKey(), let raw = Data(base64Encoded: signature), let s = try? P256.Signing.ECDSASignature(rawRepresentation: raw) else { return false }
    return key.isValidSignature(s, for: Data("claude-saat-v1\n\(ask.id)\n\(answer)\n\(ask.text)".utf8))
}

func answerFile(_ id: String) -> URL { askDir.appending(path: id + ".answer") }

// Oldest request whose hook is still waiting; leftovers of ended hooks are removed
func pendingAsk() -> Ask? {
    let files = (try? FileManager.default.contentsOfDirectory(at: askDir, includingPropertiesForKeys: nil)) ?? []
    return files.filter { $0.pathExtension == "json" }.compactMap { file -> Ask? in
        guard let a = try? JSONDecoder().decode(Ask.self, from: Data(contentsOf: file)) else { return nil }
        guard kill(a.pid, 0) == 0, Date().timeIntervalSince1970 - a.at < hookLimit else {
            try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: answerFile(a.id)); return nil
        }
        return FileManager.default.fileExists(atPath: answerFile(a.id).path) ? nil : a
    }.min { $0.at < $1.at }
}

// "allow <id> <signature>" or "deny <id> <signature>"
func takeAnswer(_ parts: [String]) -> String {
    guard parts.count == 3, let ask = pendingAsk(), ask.id == parts[1] else { return "Bu istek artık beklemiyor." }
    guard isSigned(ask, answer: parts[0], signature: parts[2]) else { return "İmza geçersiz, onay sayılmadı." }
    guard FileManager.default.createFile(atPath: answerFile(ask.id).path, contents: Data("\(parts[0]) \(parts[2])".utf8), attributes: [.posixPermissions: 0o600]) else { return "Cevap iletilemedi." }
    return parts[0] == "allow" ? "Onaylandı." : "Reddedildi."
}

// The first phone that pairs stays; replacing it means deleting phone.pub on the Mac
func pair(_ text: String) -> String? {
    guard let data = Data(base64Encoded: text), let key = try? P256.Signing.PublicKey(x963Representation: data) else { return nil }
    if FileManager.default.fileExists(atPath: phoneKeyFile.path) { return phoneKey()?.x963Representation == data ? fingerprint(key) : nil }
    return FileManager.default.createFile(atPath: phoneKeyFile.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o400]) ? fingerprint(key) : nil
}

let sensitive = "\\.env|secret|passw|parola|şifre|sifre|token|credential|\\.ssh|\\.aws|\\.gnupg|\\.netrc|\\.key\\b|\\.pem|\\.p12|\\.p8|keychain|id_rsa|id_ed|api[_-]?key|cookie|\\.claude|claude-?saat|launchagents|\\.git/|\\.zsh|\\.bash|\\.profile|deploy|publish|release|upload"
func matches(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }

// Compared one by one: a regular expression class with accented letters let a backtick through
let commandPunctuation = Set(" _./:=@,+%~&|;'\"-".unicodeScalars)
func isLetter(_ c: Unicode.Scalar) -> Bool { (0x30...0x39).contains(c.value) || (0x41...0x5A).contains(c.value) || (0x61...0x7A).contains(c.value) || (0xC0...0x24F).contains(c.value) }
func isShowable(_ c: Unicode.Scalar) -> Bool { (0x20...0x7E).contains(c.value) || (0xA1...0xAC).contains(c.value) || (0xAE...0x24F).contains(c.value) }

// The real path; for a file that does not exist yet, the real path of its folder
func realPath(_ path: String) -> String? {
    func real(_ p: String) -> String? { guard let r = realpath(p, nil) else { return nil }; defer { free(r) }; return String(cString: r) }
    let url = URL(fileURLWithPath: path).standardizedFileURL
    if let r = real(path) { return r }
    if let _ = try? FileManager.default.attributesOfItem(atPath: path) { return nil }   // a link to nowhere
    return real(url.deletingLastPathComponent().path).map { $0 + "/" + url.lastPathComponent }
}

// A list of what is allowed, not of what is forbidden: everything unknown is left to the Mac
func isPlainCommand(_ command: String) -> Bool {
    let text = command.replacingOccurrences(of: " 2>&1", with: "")
    guard !text.isEmpty, text.unicodeScalars.allSatisfy({ isLetter($0) || commandPunctuation.contains($0) }), !matches(text, sensitive) else { return false }
    let simple: Set = ["ls", "pwd", "cat", "head", "tail", "wc", "grep", "echo", "date", "which", "du", "df", "stat", "cut", "diff", "mkdir", "pytest", "tsc"]
    let sub: [String: Set<String>] = ["git": ["status", "diff", "log", "show", "add", "commit"], "swift": ["build", "test"], "cargo": ["build", "test", "check"],
                                      "go": ["build", "test", "vet"], "npm": ["test"], "pnpm": ["test"], "yarn": ["test"]]
    let scripts: Set = ["build", "test", "lint", "typecheck", "format"]
    let segments = text.replacingOccurrences(of: "&&", with: ";").replacingOccurrences(of: "||", with: ";").components(separatedBy: CharacterSet(charactersIn: ";|&"))
    return segments.allSatisfy { segment in
        let w = segment.split(separator: " ").map(String.init)
        guard let first = w.first, !w.contains(where: { matches($0, "^(-f|--force.*|-D|--delete|--hard|--amend|-o|--out.*|--exec.*|-exec.*|--no-verify|--config.*)$") }) else { return false }
        if simple.contains(first) { return true }
        guard w.count > 1 else { return false }
        if sub[first]?.contains(w[1]) == true { return true }
        return ["npm", "pnpm", "yarn"].contains(first) && w[1] == "run" && w.count > 2 && scripts.contains(w[2])
    }
}

// The full text to show, or nil when this step may be approved only on the Mac
func watchText(tool: String, input: [String: Any], cwd: String) -> String? {
    // Path inside the project, after following links, without hidden parts
    func inside(_ key: String) -> (shown: String, url: URL)? {
        guard let path = input[key] as? String, path.hasPrefix("/"), let root = realPath(cwd), let real = realPath(path) else { return nil }
        let url = URL(fileURLWithPath: real)
        guard root != "/", url.path.hasPrefix(root + "/") else { return nil }
        let shown = String(url.path.dropFirst(root.count + 1))
        guard !shown.split(separator: "/").contains(where: { $0.hasPrefix(".") }), !matches(shown, sensitive) else { return nil }
        return (shown, url)
    }
    func lines(_ s: String) -> Int { s.split(separator: "\n", omittingEmptySubsequences: false).count }
    let text: String
    switch tool {
    case "Bash":
        guard let command = input["command"] as? String, input["dangerouslyDisableSandbox"] as? Bool != true, isPlainCommand(command) else { return nil }
        text = "Komut: " + command
    case "Edit":
        guard let file = inside("file_path"), let old = input["old_string"] as? String, let new = input["new_string"] as? String,
              !old.isEmpty, !new.isEmpty, input["replace_all"] as? Bool != true else { return nil }
        text = "Dosyayı değiştir: \(file.shown) (\(lines(old)) satır yerine \(lines(new)) satır)"
    case "Write":
        guard let file = inside("file_path"), let content = input["content"] as? String, !FileManager.default.fileExists(atPath: file.url.path) else { return nil }
        text = "Yeni dosya: \(file.shown) (\(lines(content)) satır)"
    case "Read":
        guard let path = input["file_path"] as? String, let real = realPath(path) else { return nil }
        guard !matches(path, sensitive), !matches(real, sensitive) else { return nil }
        text = "Dosyayı oku: " + path
    case "WebSearch":
        guard let query = input["query"] as? String, !matches(query, sensitive) else { return nil }
        text = "Web'de ara: " + query
    default: return nil
    }
    return text.utf8.count <= 300 && text.unicodeScalars.allSatisfy(isShowable) ? text : nil
}

// Prints a decision only for a signed answer. Printing nothing leaves the normal permission prompt in charge
func runHook() -> Never {
    guard let d = (try? JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile())) as? [String: Any],
          d["hook_event_name"] as? String == "PermissionRequest", let tool = d["tool_name"] as? String, phoneKey() != nil,
          let text = watchText(tool: tool, input: d["tool_input"] as? [String: Any] ?? [:], cwd: d["cwd"] as? String ?? "/") else { exit(0) }
    let session = d["session_id"] as? String ?? ""
    let state = (try? Data(contentsOf: base.appending(path: "state/\(session).json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    let id = (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    let ask = Ask(id: id, title: state?["title"] as? String ?? URL(fileURLWithPath: d["cwd"] as? String ?? "/").lastPathComponent,
                  text: text, pid: getpid(), at: Date().timeIntervalSince1970)
    let file = askDir.appending(path: id + ".json"), parent = getppid()
    try? FileManager.default.createDirectory(at: askDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard let data = try? JSONEncoder().encode(ask), (try? data.write(to: file, options: .atomic)) != nil else { exit(0) }
    func finish(_ output: String?) -> Never {
        try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: answerFile(id))
        if let output { print(output) }
        exit(0)
    }
    while Date().timeIntervalSince1970 - ask.at < hookLimit, getppid() == parent {
        usleep(300_000)
        guard let parts = (try? String(contentsOf: answerFile(id), encoding: .utf8))?.split(separator: " ").map(String.init), parts.count == 2,
              ["allow", "deny"].contains(parts[0]), isSigned(ask, answer: parts[0], signature: parts[1]) else { continue }
        finish(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"\#(parts[0])"\#(parts[0] == "deny" ? #","message":"Kullanıcı bu adımı saatinden reddetti.""# : "")}}}"#)
    }
    finish(nil)
}
