// A sentence the user spoke on the watch, signed on the iPhone: "say <id> <unix time> <signature> <text in base64> [chat]"
import CryptoKit
import Foundation

private var used: [String: Double] = [:]   // only touched where requests are answered

// The text, or why it is refused
func takeSpoken(_ parts: [String], now: Double = Date().timeIntervalSince1970) -> (text: String?, chat: String?, problem: String) {
    guard let key = phoneKey() else { return (nil, nil, "Önce telefonda Mac bağlantısını dene'ye bas.") }
    let chat = parts.count == 6 ? parts[5] : nil
    guard parts.count == 5 || chat.map(isChat) == true, let time = Double(parts[2]), let raw = Data(base64Encoded: parts[3]), let bytes = Data(base64Encoded: parts[4]),
          let text = String(data: bytes, encoding: .utf8), let signature = try? P256.Signing.ECDSASignature(rawRepresentation: raw),
          key.isValidSignature(signature, for: Data((chat.map { "claude-saat-say-v2\n\($0)" } ?? "claude-saat-say-v1").appending("\n\(parts[1])\n\(parts[2])\n\(text)").utf8)) else { return (nil, nil, "İmza geçersiz, gönderilmedi.") }
    guard abs(now - time) < 120 else { return (nil, nil, "Komutun süresi geçmiş, gönderilmedi.") }
    guard !text.isEmpty, bytes.count <= 600, !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return (nil, nil, "Metin uygun değil.") }
    guard used[parts[1]] == nil else { return (nil, nil, "Bu komut zaten gönderildi.") }
    return (text, chat, "")
}

// Called once the job has started, so a refused sentence can be sent again
func markSpoken(_ id: String, now: Double = Date().timeIntervalSince1970) { used = used.filter { now - $0.value < 600 }; used[id] = now }

func spokenPrompt(_ text: String) -> String {
    """
    Kullanıcı saatinden sesle şunu söyledi (konuşma tanıma hatası olabilir):

    \(text)

    Şu an başında kimse yok. Silme, yayınlama, mesaj gönderme, ödeme ve git push yapma; istek bunlardan birini gerektiriyorsa ya da \
    ne istendiği belirsizse dur ve bunu yaz. Bitince sonucu en çok iki kısa cümleyle söyle.
    """
}
