import SwiftUI

// Sends the weather of Home Assistant to the watch. Uses the address and key entered in HomeFeature.
@MainActor
final class WeatherFeature: ObservableObject, WatchFeature {
    private weak var host: WatchFeatureHost?
    @Published private(set) var status = ""
    @Published private(set) var busy = false
    private var stored: WatchWeather.Report? {
        didSet { UserDefaults.standard.set(stored.flatMap { try? JSONEncoder().encode($0) }, forKey: "weatherReport") }
    }
    private var next = Date.distantPast

    // No watch app of its own
    var watchPackages: [String] { ["-"] }
    func handle(_ message: [String: Any], from package: String) async -> Bool { false }

    init() {
        stored = UserDefaults.standard.data(forKey: "weatherReport").flatMap { try? JSONDecoder().decode(WatchWeather.Report.self, from: $0) }
    }

    func attach(to host: WatchFeatureHost) { self.host = host }

    // For the assistant, in one short text
    var spoken: String {
        guard let report = stored?.at(Date()) else { return "" }
        let day = DateFormatter(), hour = DateFormatter()
        day.locale = Locale(identifier: "tr_TR"); day.dateFormat = "EEEE"; hour.dateFormat = "HH"
        return "Şu an \(report.condition) \(Int(report.temperature.rounded()))°, saatler: "
            + report.hours.filter { $0.time > Date() }.prefix(18).map { "\(hour.string(from: $0.time)) \($0.condition) \(Int($0.temperature.rounded()))°" }.joined(separator: ", ")
            + ". Günler: " + report.days.prefix(6).map { "\(day.string(from: $0.time)) \($0.condition) \(Int($0.high.rounded()))/\(Int($0.low.rounded()))°" }.joined(separator: ", ")
    }

    func watchPaired() { next = Date().addingTimeInterval(4); Task { try? await Task.sleep(for: .seconds(5)); self.watchActive() } }

    // iOS lets the app run only while the watch talks to it, so every sign of life is a chance to send
    func watchActive() {
        guard Date() >= next, !busy else { return }
        send()
    }

    func watchAsksForWeather() { if !busy { send() } }

    func send() {
        guard let host, host.isPaired else { status = "Saat bağlı değil."; return }
        busy = true
        next = Date().addingTimeInterval(1200)
        host.inBackground("weather") {
            defer { self.busy = false }
            var fresh = true
            do {
                let client = try HomeAssistantClient(address: UserDefaults.standard.string(forKey: "homeAddress") ?? "http://homeassistant.local:8123", key: HomeKey.load() ?? "")
                self.stored = try await client.weather()
            } catch {
                fresh = false
                self.next = Date().addingTimeInterval(600)
                host.log(.info, "Weather: no new report (\(error))")
            }
            guard let report = self.stored?.at(Date()) else {
                self.status = "Hava bilgisi alınamadı. Telefon ev Wi-Fi'ındayken yenilenir."
                return
            }
            do {
                try await host.sendWeather(report)
                self.status = "✓ \(Date().formatted(date: .omitted, time: .shortened)) · \(Int(report.temperature.rounded()))°" + (fresh ? "" : " (kayıtlı tahminden)")
                host.log(.success, "Weather: sent \(report.condition), \(Int(report.temperature.rounded()))°, \(report.days.count) days, \(report.hours.count) hours" + (fresh ? "" : ", stored forecast"))
            } catch {
                self.status = "Saat hava bilgisini almadı."
                self.next = Date().addingTimeInterval(600)
                host.log(.error, "Weather: \(error)")
            }
        }
    }

    func sections() -> AnyView { AnyView(WeatherSection(feature: self)) }
}

private struct WeatherSection: View {
    @ObservedObject var feature: WeatherFeature

    var body: some View {
        Section {
            Button("Havayı şimdi gönder") { feature.send() }.disabled(feature.busy)
            if feature.busy { ProgressView() } else if !feature.status.isEmpty { Text(feature.status) }
        } header: {
            Text("Saatte hava durumu")
        } footer: {
            Text("Home Assistant'taki şu anki hava, hava gösteren kadranlar için saate gider. Evden uzakta son alınan tahmin kullanılır.")
        }
    }
}

extension HomeAssistantClient {
    func weather() async throws -> WatchWeather.Report {
        let all = try await states()
        guard let now = all.filter({ $0.id.hasPrefix("weather.") && $0.state != "unavailable" && $0.state != "unknown" }).min(by: { $0.id < $1.id }),
              let temperature = Self.number(now.attributes["temperature"]) else { throw Failure.gone }
        async let hourly = forecast(now.id, "hourly")
        let daily = try await forecast(now.id, "daily")
        let sun = all.first { $0.id == "sun.sun" }?.attributes ?? [:]
        let home = all.first { $0.id == "zone.home" }?.attributes ?? [:]
        return WatchWeather.Report(
            place: "Ev", measured: Date(), condition: now.state, temperature: temperature,
            humidity: Self.number(now.attributes["humidity"]), windSpeed: Self.number(now.attributes["wind_speed"]), windBearing: Self.number(now.attributes["wind_bearing"]),
            sunrise: Self.time(sun["next_rising"]), sunset: Self.time(sun["next_setting"]),
            // Not every source has an hourly forecast
            hours: ((try? await hourly) ?? []).compactMap { entry in
                guard let time = Self.time(entry["datetime"]), let value = Self.number(entry["temperature"]) else { return nil }
                return .init(time: time, condition: entry["condition"] as? String ?? "", temperature: value, rain: Self.number(entry["precipitation"]))
            },
            days: daily.compactMap { entry in
                guard let time = Self.time(entry["datetime"]), let high = Self.number(entry["temperature"]) else { return nil }
                return .init(time: time, condition: entry["condition"] as? String ?? "", high: high, low: Self.number(entry["templow"]) ?? high)
            },
            latitude: Self.number(home["latitude"]), longitude: Self.number(home["longitude"]))
    }

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    static func time(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let plain = ISO8601DateFormatter(), fraction = ISO8601DateFormatter()
        fraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // Home Assistant writes microseconds, the formatter reads milliseconds
        return plain.date(from: text) ?? fraction.date(from: text) ?? plain.date(from: text.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression))
    }
}
