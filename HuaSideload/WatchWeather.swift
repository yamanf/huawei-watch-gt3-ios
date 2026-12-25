import Foundation

// Weather for the watch (service 0x0F): its weather app and watch faces that show weather.
// Gadgetbridge: packets/Weather.java, HuaweiWeatherManager.java
enum WatchWeather {
    static let serviceId: UInt8 = 0x0F

    enum Command {
        static let current: UInt8 = 0x01, support: UInt8 = 0x02, watchAsks: UInt8 = 0x04, unit: UInt8 = 0x05
        static let extendedSupport: UInt8 = 0x06, forecast: UInt8 = 0x08, start: UInt8 = 0x09, sunMoonSupport: UInt8 = 0x0A
    }

    struct Hour: Codable, Equatable { var time: Date, condition: String, temperature: Double, rain: Double? }
    struct Day: Codable, Equatable { var time: Date, condition: String, high: Double, low: Double }

    struct Report: Codable, Equatable {
        var place: String
        var measured: Date
        var condition: String
        var temperature: Double
        var humidity: Double?
        var windSpeed: Double?          // km/h
        var windBearing: Double?
        var sunrise: Date?
        var sunset: Date?
        var hours: [Hour]
        var days: [Day]
        // Home, for the watch only: it works out the sun with it
        var latitude: Double?
        var longitude: Double?

        // Away from home there is no new report: the hour of the stored forecast stands in for the measurement.
        // nil when the forecast does not reach this far
        func at(_ now: Date, calendar: Calendar = .current) -> Report? {
            var report = self
            report.days = days.filter { calendar.startOfDay(for: $0.time) >= calendar.startOfDay(for: now) }
            guard !report.days.isEmpty else { return nil }
            if now.timeIntervalSince(measured) > 5400 {
                guard let hour = hours.min(by: { abs($0.time.timeIntervalSince(now)) < abs($1.time.timeIntervalSince(now)) }),
                      abs(hour.time.timeIntervalSince(now)) <= 5400 else { return nil }
                report.condition = hour.condition
                report.temperature = hour.temperature
                report.humidity = nil; report.windSpeed = nil; report.windBearing = nil
            }
            report.hours = hours.filter { $0.time > now }
            report.sunrise = sunrise.flatMap { WatchWeather.move($0, to: now, calendar) }
            report.sunset = sunset.flatMap { WatchWeather.move($0, to: now, calendar) }
            return report
        }
    }

    // The same time of day on another day; the sun moves by a minute or two only
    static func move(_ time: Date, to day: Date, _ calendar: Calendar = .current) -> Date? {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: day)
    }

    // Conditions of Home Assistant to the codes of the watch
    static func icon(_ condition: String) -> UInt8 {
        switch condition {
        case "sunny", "clear-night": 0x00
        case "partlycloudy", "windy", "windy-variant": 0x01
        case "cloudy": 0x02
        case "lightning", "lightning-rainy": 0x04
        case "hail": 0x05
        case "snowy-rainy": 0x06
        case "rainy": 0x08
        case "pouring": 0x0A
        case "snowy": 0x0F
        case "fog": 0x12
        default: 0x63
        }
    }

    // What the watch says it can take
    struct Support: Equatable {
        var basic = 0, extended = 0, sunMoon = 0
        var wind: Bool { basic & 0x02 != 0 }
        var range: Bool { basic & 0x08 != 0 }
        var place: Bool { basic & 0x10 != 0 }
        var temperature: Bool { basic & 0x20 != 0 }
        var unit: Bool { basic & 0x40 != 0 }
        var time: Bool { extended & 0x01 != 0 }
        var source: Bool { extended & 0x02 != 0 }
        var icon: Bool { extended & 0x04 != 0 }
        var sun: Bool { sunMoon & 0x01 != 0 }
        var moon: Bool { sunMoon & 0x02 != 0 }
    }

    private static func degrees(_ value: Double) -> [UInt8] { [UInt8(bitPattern: Int8(max(-99, min(99, value.rounded()))))] }
    private static func seconds(_ time: Date) -> [UInt8] { .bigEndian(UInt32(max(0, time.timeIntervalSince1970))) }

    static func beaufort(_ kmh: Double) -> UInt8 {
        UInt8([1, 6, 12, 20, 29, 39, 50, 62, 75, 89, 103, 118].firstIndex { kmh < $0 } ?? 12)
    }

    // 1 = NE … 8 = N
    static func direction(_ bearing: Double) -> UInt8 {
        let eighth = Int((bearing / 45).rounded()) % 8
        return UInt8(eighth <= 0 ? 8 : eighth)
    }

    static func current(_ report: Report, _ support: Support, now: Date) -> HuaweiTLV {
        var tlv = HuaweiTLV()
        var inner = HuaweiTLV()
        if support.icon { inner = inner.with(0x02, [icon(report.condition)]) }
        if support.wind { inner = inner.with(0x03, [report.windBearing.map(direction) ?? 0, report.windSpeed.map(beaufort) ?? 0]) }
        if support.icon || support.wind { tlv = tlv.with(0x81, inner.serialize()) }
        if support.range, let today = report.days.first {
            // The day's range always includes what it is now
            tlv = tlv.with(0x85, HuaweiTLV().with(0x06, degrees(min(today.low, report.temperature)))
                .with(0x07, degrees(max(today.high, report.temperature))).serialize())
        }
        if support.place { tlv = tlv.with(0x08, Array(report.place.utf8)) }
        if support.temperature { tlv = tlv.with(0x09, degrees(report.temperature)) }
        if support.unit { tlv = tlv.with(0x0A, [0]) }
        if support.time { tlv = tlv.with(0x0C, seconds(now)) }
        if support.source { tlv = tlv.with(0x0E, Array("Home Assistant".utf8)) }
        return tlv
    }

    // Service 0x18, command 0x07 (GpsAndTime.java): numbers with a point are little-endian here, unlike everything else
    static func position(_ latitude: Double, _ longitude: Double, _ time: Date) -> HuaweiTLV {
        func bytes(_ value: Double) -> [UInt8] { withUnsafeBytes(of: ((value * 1e7).rounded() / 1e7).bitPattern.littleEndian) { Array($0) } }
        return HuaweiTLV().with(0x01, seconds(time)).with(0x02, bytes(latitude)).with(0x03, bytes(longitude))
    }

    // 1 = new moon, 2 waxing crescent, 3 first quarter … 5 full moon … 8 waning crescent
    static func moonPhase(_ date: Date) -> UInt8 {
        // Days since the new moon of 6 January 2000, 18:14 UTC
        let age = (date.timeIntervalSince1970 - 947_182_440) / 86400 / 29.530588853
        let degrees = (age - age.rounded(.down)) * 360
        switch degrees {
        case ...6, 354...: return 1
        case ..<90: return 2
        case ...96: return 3
        case ..<174: return 4
        case ...186: return 5
        case ..<264: return 6
        case ...276: return 7
        default: return 8
        }
    }

    // The GT 3 takes a forecast only with exactly this many hours and days in it (0x1C139 otherwise)
    static let hourCount = 24, dayCount = 8

    // What to put into the forecast. The watch refuses all of it when it dislikes one part, so smaller ones are tried after a refusal
    struct Parts: Equatable { var blanks = true, sun = true, moon = true }
    static let attempts: [Parts] = [Parts(), Parts(blanks: false), Parts(sun: false), Parts(blanks: false, sun: false, moon: false)]

    static func forecast(_ report: Report, _ support: Support, now: Date, parts: Parts = Parts(), calendar: Calendar = .current) -> HuaweiTLV {
        var hours = HuaweiTLV(), days = HuaweiTLV()
        let first = report.hours.first?.time ?? Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3600).rounded(.up) * 3600)
        for index in 0..<hourCount {
            // Beyond the end of the forecast: "unknown" without a temperature, or the last known one if the watch wants all fields
            let hour = index < report.hours.count ? report.hours[index] : nil
            let last = report.hours.last
            let time = hour?.time ?? (last?.time ?? first).addingTimeInterval(Double(index - max(0, report.hours.count - 1)) * 3600)
            var tlv = HuaweiTLV().with(0x03, seconds(time))
            if support.icon { tlv = tlv.with(0x04, [icon(hour?.condition ?? "")]) }
            if support.range || support.temperature, let value = hour?.temperature ?? (parts.blanks ? nil : last?.temperature ?? report.temperature) { tlv = tlv.with(0x05, degrees(value)) }
            hours = hours.with(0x82, tlv.serialize())
        }
        for index in 0..<dayCount {
            // The same time on each following day, as Gadgetbridge does
            let date = now.addingTimeInterval(Double(index) * 86400)
            let day = index < report.days.count ? report.days[index] : nil
            var tlv = HuaweiTLV().with(0x12, seconds(date))
            if support.icon { tlv = tlv.with(0x13, [icon(index == 0 ? report.condition : day?.condition ?? "")]) }
            if support.range, let known = day ?? (parts.blanks ? nil : report.days.last) {
                tlv = tlv.with(0x14, degrees(index == 0 ? max(known.high, report.temperature) : known.high))
                    .with(0x15, degrees(index == 0 ? min(known.low, report.temperature) : known.low))
            }
            // A time outside its day makes the watch drop all weather, so these are always moved onto the day itself
            if support.sun, parts.sun, let rise = report.sunrise.flatMap({ move($0, to: date, calendar) }), let set = report.sunset.flatMap({ move($0, to: date, calendar) }), rise < set {
                tlv = tlv.with(0x16, seconds(rise)).with(0x17, seconds(set))
            }
            if support.moon, parts.moon { tlv = tlv.with(0x1E, [moonPhase(date)]) }
            days = days.with(0x91, tlv.serialize())
        }
        return HuaweiTLV().with(0x81, hours.serialize()).with(0x90, days.serialize())
    }
}

extension HuaweiSession {
    // Same order as Gadgetbridge: announce, ask what the watch takes, then the weather itself
    // Returns the parts of the forecast the watch took; nil if it took only the current weather
    func sendWeather(_ report: WatchWeather.Report, now: Date = Date(), first: WatchWeather.Parts? = nil, forecast: Bool = true) async throws -> (WatchWeather.Support, WatchWeather.Parts?) {
        typealias Command = WatchWeather.Command
        let service = WatchWeather.serviceId, ask = HuaweiTLV().with(0x01)
        let known = try await supportedCommands([(service, [Command.current, Command.unit, Command.extendedSupport, Command.forecast, Command.sunMoonSupport])])[service] ?? []
        guard known.contains(Command.current) else { throw HuaweiAuthError.unexpected("weather is not supported by this watch") }

        // Some watches do not answer this one, which does not matter
        if let start = try? await request(service, Command.start, HuaweiTLV().with(0x01, [0x03]), label: "weather start", timeout: 3, quiet: true),
           let code = start.tlv?.int(0x7F), code != HuaweiPacket.resultSuccess, code != 0x186A3 {
            throw HuaweiAuthError.unexpected(String(format: "weather start 0x%X", code))
        }
        var support = WatchWeather.Support()
        if known.contains(Command.unit) {
            _ = try? await request(service, Command.unit, HuaweiTLV().with(0x01, [0]), label: "weather unit", timeout: 3, quiet: true)
        }
        support.basic = try await request(service, Command.support, ask, label: "weather support", quiet: true).tlv?.int(0x01) ?? 0
        if known.contains(Command.extendedSupport) {
            support.extended = try await request(service, Command.extendedSupport, ask, label: "weather extended", quiet: true).tlv?.int(0x01) ?? 0
        }
        if known.contains(Command.sunMoonSupport) {
            support.sunMoon = try await request(service, Command.sunMoonSupport, ask, label: "weather sun", quiet: true).tlv?.int(0x01) ?? 0
        }
        try await deliver(Command.current, WatchWeather.current(report, support, now: now), sliced: false)
        if forecast, known.contains(Command.forecast) {
            _ = await sendPosition(report, now.addingTimeInterval(-86400))
            for parts in (first.map { [$0] } ?? []) + WatchWeather.attempts {
                do {
                    try await deliver(Command.forecast, WatchWeather.forecast(report, support, now: now, parts: parts), sliced: true)
                    return (support, parts)
                } catch HuaweiAuthError.unexpected { continue }
            }
        }
        return (support, nil)
    }

    // Returns what the watch answered, for the log
    func sendPosition(_ report: WatchWeather.Report, _ time: Date) async -> String {
        guard let latitude = report.latitude, let longitude = report.longitude else { return "no position" }
        let known = (try? await supportedCommands([(0x18, [0x01, 0x02, 0x03, 0x06, 0x07])]))?[0x18] ?? []
        guard known.contains(0x06) || known.contains(0x07) else { return "not supported \(known)" }
        let answer = try? await request(0x18, 0x07, WatchWeather.position(latitude, longitude, time), label: "position", timeout: 3, quiet: true)
        return "supported \(known), " + (answer?.tlv?.int(0x7F).map { String(format: "0x%X", $0) } ?? "no code")
    }

    // Called only from the Mac (HUASIDELOAD_FORECAST): what the watch says to each form; the first one goes again at the end
    func probeForecast(_ report: WatchWeather.Report) async -> [String] {
        let support = WatchWeather.Support(basic: 0xFF, extended: 0x0F, sunMoon: 0x03), now = Date()
        var lines: [String] = []
        for parts in WatchWeather.attempts + [WatchWeather.Parts()] {
            do {
                let answer = try await request(WatchWeather.serviceId, WatchWeather.Command.forecast, WatchWeather.forecast(report, support, now: now, parts: parts), label: "probe", sliced: true, timeout: 5, quiet: true)
                lines.append("\(parts): " + (answer.tlv?.int(0x7F).map { String(format: "0x%X", $0) } ?? "no code"))
            } catch { lines.append("\(parts): \(error)") }
        }
        return lines
    }

    private func deliver(_ command: UInt8, _ tlv: HuaweiTLV, sliced: Bool) async throws {
        let answer = try await request(WatchWeather.serviceId, command, tlv, label: "weather \(command)", sliced: sliced, quiet: true)
        if let code = answer.tlv?.int(0x7F), code != HuaweiPacket.resultSuccess {
            throw HuaweiAuthError.unexpected(String(format: "weather %d: 0x%X", command, code))
        }
    }
}
