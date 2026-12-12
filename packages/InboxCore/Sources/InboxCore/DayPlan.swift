import Foundation

/// Wall-clock days can be shorter or longer than 24 hours.
public struct DayPlan: Sendable {
    public static let slot: TimeInterval = 30 * 60
    public let interval: DateInterval
    public let slots: [Date]

    public init(day: Date, calendar: Calendar = .current) {
        let range = calendar.dateInterval(of: .day, for: day)!
        interval = range
        slots = stride(from: 0, to: range.duration, by: Self.slot).map(range.start.addingTimeInterval)
    }

    public struct Block: Identifiable, Sendable {
        public let id: String
        public let interval: DateInterval
        public let title: String
        public let needID: String?
        public let colorHex: String?
        public let allDay: Bool
        public let busy: Bool

        public init(id: String, interval: DateInterval, title: String, needID: String? = nil,
                    colorHex: String? = nil, allDay: Bool = false, busy: Bool = true) {
            self.id = id
            self.interval = interval
            self.title = title
            self.needID = needID
            self.colorHex = colorHex
            self.allDay = allDay
            self.busy = busy
        }

        public init?(need: ReminderSnapshot) {
            guard let day = need.dueDate, !need.isCompleted else { return nil }
            if let time = need.scheduledAt {
                self.init(id: "need-" + need.id, interval: DateInterval(start: time, duration: DayPlan.slot),
                          title: need.title, needID: need.id)
            } else {
                self.init(id: "need-" + need.id, interval: Calendar.current.dateInterval(of: .day, for: day)!,
                          title: need.title, needID: need.id, allDay: true, busy: false)
            }
        }

        public func overlaps(_ range: DateInterval) -> Bool {
            interval.start < range.end && interval.end > range.start
        }
    }

    public struct Position: Identifiable, Sendable {
        public let block: Block
        public var id: String { block.id }
        public let offset: Double
        public let length: Double
        public let lane: Int
        public fileprivate(set) var lanes: Int
    }

    /// Each connected group of overlapping events shares the available width.
    /// Calculate in half hours, clipping overnight meetings to the visible day.
    public func positions(for blocks: [Block]) -> [Position] {
        var result: [Position] = []
        var ends: [Double] = []
        var groupStart = 0
        func finishGroup() {
            for index in groupStart..<result.count { result[index].lanes = ends.count }
        }
        for block in blocks.filter({ !$0.allDay && $0.overlaps(interval) })
            .sorted(by: { $0.interval.start < $1.interval.start }) {
            let start = max(block.interval.start, interval.start)
            let end = min(block.interval.end, interval.end)
            let offset = start.timeIntervalSince(interval.start) / Self.slot
            let length = max(0.65, end.timeIntervalSince(start) / Self.slot)
            if ends.allSatisfy({ $0 <= offset }) {
                finishGroup()
                groupStart = result.count
                ends = []
            }
            let lane = ends.firstIndex { $0 <= offset } ?? ends.count
            if lane == ends.count { ends.append(0) }
            ends[lane] = offset + length
            result.append(Position(block: block, offset: offset, length: length, lane: lane, lanes: 1))
        }
        finishGroup()
        return result
    }

    /// A partial overlap makes the whole slot unavailable.
    public func openings(among blocks: [Block], after now: Date) -> [Date] {
        slots.filter { date in
            guard date >= now else { return false }
            let range = DateInterval(start: date, duration: Self.slot)
            return !blocks.contains { $0.busy && $0.overlaps(range) }
        }
    }

    /// Offer a range of times without making people scan every half hour.
    public static func suggestions(from free: [Date], calendar: Calendar = .current) -> [Date] {
        [9..<12, 12..<15, 15..<18, 18..<22].compactMap { window in
            free.first { window.contains(calendar.component(.hour, from: $0)) }
        }
    }

    public static func conflicts(at time: Date, excluding id: String, in blocks: [Block]) -> [Block] {
        let proposed = DateInterval(start: time, duration: slot)
        return blocks.filter { $0.needID != id && $0.busy && $0.overlaps(proposed) }
    }
}
