import XCTest
@testable import HuaSideloadParsing

final class WatchWeatherTests: XCTestCase {
    private var calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Istanbul")!; return c }()
    private let all = WatchWeather.Support(basic: 0xFF, extended: 0x07, sunMoon: 0x03)
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }

    private func report() -> WatchWeather.Report {
        .init(place: "Ev", measured: at(24, 15), condition: "cloudy", temperature: 14.4, humidity: 89, windSpeed: 9, windBearing: 12.9, sunrise: at(25, 8, 35), sunset: at(24, 17, 53),
              hours: (0..<48).map { .init(time: at(24, 16).addingTimeInterval(Double($0) * 3600), condition: $0 < 10 ? "rainy" : "snowy", temperature: 10 - Double($0) / 2, rain: nil) },
              days: (0..<6).map { .init(time: at(24 + $0, 12), condition: "rainy", high: 14 - Double($0) * 3, low: 10 - Double($0) * 3) })
    }

    func testCurrent() throws {
        let tlv = WatchWeather.current(report(), all, now: at(24, 15))
        let inner = try HuaweiTLV.parse(XCTUnwrap(tlv.value(0x81)))
        XCTAssertEqual(inner.value(0x02), [0x02])
        XCTAssertEqual(inner.value(0x03), [8, 2])
        let range = try HuaweiTLV.parse(XCTUnwrap(tlv.value(0x85)))
        XCTAssertEqual(range.value(0x06), [10])
        XCTAssertEqual(range.value(0x07), [14])
        XCTAssertEqual(tlv.value(0x09), [14])
        XCTAssertEqual(tlv.value(0x0A), [0])
        XCTAssertEqual(tlv.int(0x0C), Int(at(24, 15).timeIntervalSince1970))
    }

    func testOnlySupportedFields() {
        XCTAssertEqual(WatchWeather.current(report(), .init(basic: 0x21), now: at(24, 15)).items.map(\.tag), [0x09])
    }

    func testBelowZero() throws {
        var cold = report(); cold.temperature = -3.4
        let tlv = WatchWeather.current(cold, all, now: at(24, 15))
        XCTAssertEqual(tlv.value(0x09), [0xFD])
        XCTAssertEqual(try HuaweiTLV.parse(XCTUnwrap(tlv.value(0x85))).value(0x06), [0xFD])
    }

    // A sunrise outside its day makes the watch show no weather at all
    func testSunStaysInsideItsDay() throws {
        let now = at(24, 15), tlv = WatchWeather.forecast(try XCTUnwrap(report().at(now, calendar: calendar)), all, now: now, calendar: calendar)
        let days = try HuaweiTLV.parse(XCTUnwrap(tlv.value(0x90))).items.map { try HuaweiTLV.parse($0.value) }
        XCTAssertEqual(days.count, 8)
        XCTAssertEqual(days.map { $0.value(0x14) != nil }, [true, true, true, true, true, true, false, false])
        XCTAssertEqual(days[7].value(0x13), [0x63])
        for day in days {
            let date = Date(timeIntervalSince1970: Double(try XCTUnwrap(day.int(0x12))))
            for tag: UInt8 in [0x16, 0x17] {
                XCTAssertTrue(calendar.isDate(Date(timeIntervalSince1970: Double(try XCTUnwrap(day.int(tag)))), inSameDayAs: date))
            }
        }
        XCTAssertEqual(try HuaweiTLV.parse(XCTUnwrap(tlv.value(0x81))).items.count, 24)
    }

    func testStoredForecastAwayFromHome() throws {
        let later = try XCTUnwrap(report().at(at(25, 9, 10), calendar: calendar))
        XCTAssertEqual(later.condition, "snowy")
        XCTAssertEqual(later.temperature, 1.5)
        XCTAssertEqual(later.days.count, 5)
        XCTAssertEqual(later.sunrise, at(25, 8, 35))
        XCTAssertNil(report().at(at(28, 9), calendar: calendar))
        XCTAssertNil(report().at(at(31, 9), calendar: calendar))
    }

    func testMoonPhase() {
        XCTAssertEqual([at(9, 4), at(17, 9), at(24, 4), at(28, 12), at(31, 20)].map(WatchWeather.moonPhase), [1, 3, 5, 6, 7])
    }

    // The watch refuses any other number of hours or days
    func testAlwaysTheSameNumberOfHoursAndDays() throws {
        var short = report(); short.hours = Array(short.hours.prefix(5)); short.days = Array(short.days.prefix(2))
        var none = report(); none.hours = []; none.sunrise = nil
        for (value, parts) in [(short, WatchWeather.Parts()), (short, .init(blanks: false)), (none, .init()), (none, .init(blanks: false, sun: false, moon: false))] {
            let tlv = WatchWeather.forecast(value, all, now: at(24, 15, 20), parts: parts, calendar: calendar)
            let hours = try HuaweiTLV.parse(XCTUnwrap(tlv.value(0x81))).items.map { try HuaweiTLV.parse($0.value) }
            let days = try HuaweiTLV.parse(XCTUnwrap(tlv.value(0x90))).items.map { try HuaweiTLV.parse($0.value) }
            XCTAssertEqual(hours.count, 24); XCTAssertEqual(days.count, 8)
            let first = try XCTUnwrap(hours[0].int(0x03))
            XCTAssertEqual(first, Int(at(24, 16).timeIntervalSince1970))
            XCTAssertEqual(hours.map { $0.int(0x03) }, (0..<24).map { first + $0 * 3600 })
            if !parts.blanks { XCTAssertTrue(hours.allSatisfy { $0.value(0x05) != nil } && days.allSatisfy { $0.value(0x14) != nil && $0.value(0x15) != nil }) }
        }
    }

    func testPartsLeaveOutWhatTheySay() throws {
        let tlv = WatchWeather.forecast(report(), all, now: at(24, 15), parts: .init(sun: false), calendar: calendar)
        let day = try HuaweiTLV.parse(try XCTUnwrap(try HuaweiTLV.parse(XCTUnwrap(tlv.value(0x90))).items.first).value)
        XCTAssertEqual(day.items.map(\.tag), [0x12, 0x13, 0x14, 0x15, 0x1E])
    }

    func testPosition() {
        let tlv = WatchWeather.position(1.5, -2, Date(timeIntervalSince1970: 256))
        XCTAssertEqual(tlv.value(0x01), [0, 0, 1, 0])
        XCTAssertEqual(tlv.value(0x02), [0, 0, 0, 0, 0, 0, 0xF8, 0x3F])
        XCTAssertEqual(tlv.value(0x03), [0, 0, 0, 0, 0, 0, 0, 0xC0])
    }

    func testWind() {
        XCTAssertEqual([0, 350, 45, 180, 270].map(WatchWeather.direction), [8, 8, 1, 4, 6])
        XCTAssertEqual([0, 9, 62, 200].map(WatchWeather.beaufort), [0, 2, 8, 12])
    }
}
