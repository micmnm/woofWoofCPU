import Foundation

/// Local-time window (22:00-08:00) in which the dog never barks aloud.
public enum QuietHours {
    public static func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= 22 || hour < 8
    }
}
