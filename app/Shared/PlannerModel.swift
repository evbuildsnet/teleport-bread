import EventKit
import InboxCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Only Bread can consume these drags. Titles and notes never leave the app.
struct NeedDrag: Codable, Transferable {
    let id: String
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "dev.ev.teleportbread.need"))
            .visibility(.ownProcess)
    }
}

/// EventKit's synchronous event fetch runs off the UI thread. No event objects
/// cross the actor boundary and we never write to the user's calendars.
private actor CalendarReader {
    private let store = EKEventStore()

    func requestAccess() async throws -> Bool {
        try await store.requestFullAccessToEvents()
    }

    func read(_ range: DateInterval) -> [DayPlan.Block] {
        let query = store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
        return store.events(matching: query).compactMap { event in
            guard event.status != .canceled, let start = event.startDate, let end = event.endDate,
                  end >= start else { return nil }
            return DayPlan.Block(
                id: "\(event.calendarItemIdentifier)-\(start.timeIntervalSinceReferenceDate)",
                interval: DateInterval(start: start, end: max(end, start.addingTimeInterval(60))),
                title: event.title?.isEmpty == false ? event.title : "Busy",
                colorHex: Self.hex(event.calendar.cgColor), allDay: event.isAllDay,
                busy: event.availability != .free
            )
        }
    }

    private static func hex(_ color: CGColor?) -> String? {
        guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
              let values = color?.converted(to: rgb, intent: .defaultIntent, options: nil)?.components,
              values.count >= 3 else { return nil }
        return String(format: "#%02X%02X%02X", Int(values[0] * 255), Int(values[1] * 255), Int(values[2] * 255))
    }
}

@MainActor @Observable
final class PlannerModel {
    var day = Calendar.current.startOfDay(for: .now)
    private var today = Calendar.current.startOfDay(for: .now)
    var weekView = false
    var error: String?
    private(set) var events: [DayPlan.Block] = []
    private(set) var access = EKEventStore.authorizationStatus(for: .event)
    private let reader = CalendarReader()

    // Keep the next seven days together even when today is a weekend.
    var week: DateInterval {
        let cal = Calendar.current
        let distance = cal.dateComponents([.day], from: today, to: day).day ?? 0
        let offset = ((distance % 7) + 7) % 7
        let start = cal.date(byAdding: .day, value: -offset, to: day)!
        return DateInterval(start: start, end: cal.date(byAdding: .day, value: 7, to: start)!)
    }
    var days: [Date] {
        (0..<7).map { Calendar.current.date(byAdding: .day, value: $0, to: week.start)! }
    }

    func show(_ date: Date) {
        day = Calendar.current.startOfDay(for: date)
        weekView = false
    }

    func step(_ weeks: Int) {
        day = Calendar.current.date(byAdding: .weekOfYear, value: weeks, to: day) ?? day
    }

    func connect() async {
        do {
            let granted = try await reader.requestAccess()
            if granted { access = .fullAccess }
            await refresh()
        } catch {
            self.error = "Couldn’t connect to Calendar. Check Calendar access in Settings."
        }
    }

    func eventsForScheduling(at date: Date) async -> [DayPlan.Block] {
        #if os(macOS)
        if ProcessInfo.processInfo.environment["TELEPORTBREAD_PREVIEW"] != nil { return events }
        #endif
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        return await reader.read(.init(start: date, duration: DayPlan.slot))
    }

    func refresh() async {
        let current = Calendar.current.startOfDay(for: .now)
        if today != current {
            if day == today { day = current }
            today = current
        }
        let range = week
        #if os(macOS)
        if ProcessInfo.processInfo.environment["TELEPORTBREAD_PREVIEW"] != nil {
            access = .fullAccess
            events = days.flatMap { day in
                [(9, "Design review"), (14, "Afternoon walk")].map { hour, title in
                    let start = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
                    return DayPlan.Block(id: "\(start)", interval: .init(start: start, duration: 3600),
                                         title: title, colorHex: hour == 9 ? "#8565CD" : "#198568")
                }
            }
            return
        }
        #endif
        access = EKEventStore.authorizationStatus(for: .event)
        guard access == .fullAccess else { events = []; return }
        let fetched = await reader.read(range)
        guard !Task.isCancelled, range == week, access == .fullAccess else { return }
        events = fetched
    }
}
