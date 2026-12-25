import Foundation

// Reads the devices of Home Assistant and runs the calls that HomeCatalog allows
struct HomeAssistantClient {
    enum Failure: Error { case address, noKey, badKey, rejected, blocked, unreachable, gone, server(Int) }

    let base: URL
    let key: String

    // The key travels unencrypted over http, so http is accepted only for addresses inside the home network
    init(address: String, key: String) throws {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text), let host = parts.host?.lowercased(), !host.isEmpty,
              parts.scheme == "https" || (parts.scheme == "http" && Self.isLocal(host)) else { throw Failure.address }
        var root = URLComponents()
        root.scheme = parts.scheme; root.host = parts.host; root.port = parts.port
        guard let url = root.url else { throw Failure.address }
        base = url
        self.key = Self.cleaned(key)
        guard !self.key.isEmpty else { throw Failure.noKey }
        guard Self.looksWhole(self.key) else { throw Failure.badKey }
    }

    // Pasting often brings line breaks or a leading "Bearer"
    static func cleaned(_ key: String) -> String {
        var text = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("bearer ") { text = String(text.dropFirst(7)) }
        return text.filter { !$0.isWhitespace }
    }

    // A long-lived access token is three parts of letters, digits, - and _ joined by dots
    static func looksWhole(_ key: String) -> Bool {
        key.count >= 100 && key.range(of: "^[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+$", options: .regularExpression) != nil
    }

    static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") { return true }
        let n = host.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
        guard n.count == 4, n.allSatisfy({ (0...255).contains($0) }) else { return false }
        return n[0] == 10 || n[0] == 127 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16...31).contains(n[1]))
    }

    func states() async throws -> [HomeCatalog.Entity] {
        let data = try await request("api/states", body: nil)
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw Failure.server(0) }
        return list.compactMap { entry in
            guard let id = entry["entity_id"] as? String else { return nil }
            let attributes = entry["attributes"] as? [String: Any] ?? [:]
            return HomeCatalog.Entity(id: id, name: attributes["friendly_name"] as? String ?? id, state: entry["state"] as? String ?? "", attributes: attributes)
        }
    }

    // Which device and which integration each entity belongs to. Not part of the states; needs an administrator's key
    struct Origin { let device: String, entry: String, platform: String, hidden: Bool }

    func origins() async throws -> [String: Origin] {
        let template = """
        {%- set tv = integration_entities('androidtv_remote') -%}{%- set atv = integration_entities('apple_tv') -%}{%- set ns = namespace(o=[]) -%}
        {%- for s in states if s.domain in ['light','switch','climate','media_player','remote','button','cover'] -%}
        {%- set ns.o = ns.o + [[s.entity_id, (device_attr(s.entity_id,'name_by_user') or device_attr(s.entity_id,'name') or '') | string,
        (config_entry_id(s.entity_id) or '') | string, 'tv' if s.entity_id in tv else 'atv' if s.entity_id in atv else '', is_hidden_entity(s.entity_id)]] -%}
        {%- endfor -%}{{ ns.o | to_json }}
        """
        let data = try await request("api/template", body: ["template": template])
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[Any]] else { throw Failure.server(0) }
        var result: [String: Origin] = [:]
        for row in list where row.count == 5 {
            guard let id = row[0] as? String else { continue }
            result[id] = Origin(device: row[1] as? String ?? "", entry: row[2] as? String ?? "", platform: row[3] as? String ?? "", hidden: row[4] as? Bool ?? false)
        }
        return result
    }

    func run(_ call: HomeCatalog.Call) async throws { _ = try await request("api/services/" + call.service, body: call.data) }

    // Entries of the "daily" or "hourly" forecast of a weather entity
    func forecast(_ entity: String, _ type: String) async throws -> [[String: Any]] {
        let data = try await request("api/services/weather/get_forecasts", query: "return_response", body: ["entity_id": entity, "type": type])
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let all = reply["service_response"] as? [String: Any],
              let one = all[entity] as? [String: Any], let list = one["forecast"] as? [[String: Any]] else { throw Failure.server(0) }
        return list
    }

    private func request(_ path: String, query: String? = nil, body: [String: Any]?) async throws -> Data {
        var parts = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        parts?.query = query
        guard let url = parts?.url else { throw Failure.address }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let result: (Data, URLResponse)
        do {
            // The Wi-Fi of a sleeping iPhone can lose the first question. Only reading is tried twice, a command never
            if body == nil || path == "api/template" {
                var first = request
                first.timeoutInterval = 2.5
                do { result = try await session.data(for: first) } catch {
                    try Task.checkCancellation()
                    result = try await session.data(for: request)
                }
            } else { result = try await session.data(for: request) }
        } catch { throw Failure.unreachable }
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw Failure.rejected }
        if status == 403 { throw Failure.blocked }
        guard status == 200 || status == 201 else { throw Failure.server(status) }
        return result.0
    }

    // The key must not follow a redirect to another address
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
}
