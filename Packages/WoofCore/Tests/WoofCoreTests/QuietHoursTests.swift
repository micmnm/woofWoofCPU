import Foundation
import Testing
@testable import WoofCore

@Suite struct QuietHoursTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: hour, minute: minute))!
    }

    @Test func boundaries() {
        #expect(!QuietHours.contains(at(21, 59), calendar: calendar))
        #expect(QuietHours.contains(at(22), calendar: calendar))
        #expect(QuietHours.contains(at(0), calendar: calendar))
        #expect(QuietHours.contains(at(7, 59), calendar: calendar))
        #expect(!QuietHours.contains(at(8), calendar: calendar))
        #expect(!QuietHours.contains(at(12), calendar: calendar))
    }
}
