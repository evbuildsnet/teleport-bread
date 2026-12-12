import Foundation
import Testing
@testable import InboxCore

@Suite struct DayPlanTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    @Test func daylightSavingDaysDoNotInventOrLoseSlots() {
        for (month, day, count) in [(3, 8, 46), (11, 1, 50), (6, 1, 48)] {
            let date = calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
            let plan = DayPlan(day: date, calendar: calendar)
            #expect(plan.slots.count == count)
            #expect(Set(plan.slots).count == count)
            #expect(plan.slots.last?.addingTimeInterval(DayPlan.slot) == plan.interval.end)
        }
    }

    @Test func overlappingEventsShareWidthAndTouchingEventsAreFree() {
        let plan = DayPlan(day: .now)
        func block(_ id: String, _ from: Int, _ to: Int) -> DayPlan.Block {
            let start = plan.interval.start.addingTimeInterval(Double(from) * DayPlan.slot)
            return .init(id: id, interval: .init(start: start, duration: Double(to-from) * DayPlan.slot),
                         title: id, needID: id)
        }
        let events = [block("overnight", -2, 1), block("a", 0, 3), block("b", 1, 2), block("alone", 3, 4)]
        let layout = plan.positions(for: events)
        #expect(layout.map(\.lanes) == [2, 2, 2, 1])
        #expect(layout.first?.length == 1)
        #expect(DayPlan.conflicts(at: plan.slots[1], excluding: "a", in: events).map(\.id) == ["b"])
        #expect(DayPlan.conflicts(at: plan.slots[4], excluding: "a", in: events).isEmpty)
    }

    @Test func suggestedTimesSkipPartialMeetingsAndPastStarts() {
        let plan = DayPlan(day: calendar.date(from: DateComponents(year: 2026, month: 12, day: 14))!, calendar: calendar)
        let noon = plan.slots[24]
        let busy = DayPlan.Block(id: "meeting", interval: .init(start: noon.addingTimeInterval(600), duration: 1800), title: "Lunch")
        let free = DayPlan.Block(id: "optional", interval: .init(start: plan.slots[30], duration: 3600), title: "Optional", busy: false)
        let times = plan.openings(among: [busy, free], after: noon)
        #expect(times == Array(plan.slots.dropFirst(26)))
        #expect(DayPlan.suggestions(from: times, calendar: calendar) == [plan.slots[26], plan.slots[30], plan.slots[36]])
    }

    @Test func midnightIsDifferentFromAllDay() {
        let midnight = Calendar.current.startOfDay(for: .now)
        #expect(EventKitSource.scheduledTime(from: EventKitSource.timedComponents(from: midnight)) == midnight)
        #expect(EventKitSource.scheduledTime(from: EventKitSource.dateOnlyComponents(from: midnight)) == nil)
    }

    @MainActor @Test func movingAndClearingTimeKeepsOneReminderAndItsNotes() async throws {
        let today = Calendar.current.startOfDay(for: .now)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today)!
        let need = ReminderSnapshot(id: "n", listID: "l", listTitle: "Work", title: "Book", dueDate: today, note: "Details")
        let source = InMemorySource(seed: [need])
        try await source.schedule(id: need.id, at: today)
        try await source.schedule(id: need.id, at: tomorrow.addingTimeInterval(3600))
        let moved = await source.fetchIncomplete(inLists: nil)
        #expect(moved.count == 1)
        #expect(moved.first?.scheduledAt == tomorrow.addingTimeInterval(3600))
        #expect(InboxEngine().sections(from: moved, today: today).snoozed.first?.id == need.id)
        try await source.schedule(id: need.id, at: nil)
        let cleared = await source.fetchIncomplete(inLists: nil)
        #expect(cleared.first?.scheduledAt == nil)
        #expect(cleared.first?.dueDate == tomorrow)
        #expect(cleared.first?.note == "Details")
        let untimed = try #require(cleared.compactMap(DayPlan.Block.init(need:)).first)
        #expect(untimed.allDay && !untimed.busy)
    }
}
