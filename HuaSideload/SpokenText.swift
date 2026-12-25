import Foundation

// Collects what the recognizer hears. After a pause it sometimes starts over with an empty text: keep the earlier part
struct SpokenText {
    static let maxBytes = 500   // one watch message, and short enough to read there before sending
    private var kept = "", current = ""

    var text: String {
        var s = (kept + " " + current).components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        while s.utf8.count > Self.maxBytes { s.removeLast() }
        return s
    }
    var isFull: Bool { (kept + " " + current).utf8.count >= Self.maxBytes }

    // Returns whether something changed
    mutating func heard(_ new: String) -> Bool {
        guard new != current, !new.isEmpty else { return false }
        if new.count * 2 < current.count, !current.lowercased().hasPrefix(new.lowercased()) { kept += " " + current }
        current = new
        return true
    }
}
