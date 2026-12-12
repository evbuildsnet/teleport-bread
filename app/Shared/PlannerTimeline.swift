import InboxCore
import SwiftUI

struct PlannerTimeline: View {
    let day: DayPlan
    let blocks: [DayPlan.Block]
    let selection: String?
    let focus: Date?
    let place: (String?, Date) -> Void
    let inspect: (DayPlan.Block) -> Void

    private struct Scale: Equatable {
        let date: Date
        let height: CGFloat
    }

    @State private var hovering: Date?
    @State private var pointer: Date?
    #if os(iOS)
    @ScaledMetric private var rowHeight: CGFloat = 40
    @ScaledMetric private var gutter: CGFloat = 67
    #else
    private let rowHeight: CGFloat = 32
    private let gutter: CGFloat = 62
    #endif

    var body: some View {
        let positions = day.positions(for: blocks)
        let occupied = Set(day.slots.filter { date in
            positions.contains { $0.block.interval.start <= date && date < $0.block.interval.end }
        })
        ScrollViewReader { proxy in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        ForEach(day.slots, id: \.self) { time in
                            slot(time, occupied: occupied.contains(time)).id(time)
                        }
                    }
                    if Calendar.current.isDateInToday(day.interval.start) {
                        TimelineView(.everyMinute) { context in
                            let progress = context.date.timeIntervalSince(day.interval.start) / DayPlan.slot
                            Rectangle().fill(.red).frame(height: 1)
                                .overlay(alignment: .leading) { Circle().fill(.red).frame(width: 6, height: 6) }
                                .padding(.leading, gutter - 6)
                                .offset(y: progress * rowHeight)
                        }
                        .allowsHitTesting(false)
                    }
                    // Keep the current-time line behind event and reminder titles.
                    GeometryReader { geometry in
                        ForEach(positions) { position in
                            let width = max(1, (geometry.size.width - gutter) / CGFloat(position.lanes))
                            blockButton(position.block)
                                .frame(width: max(1, width - 3), height: position.length * rowHeight - 2)
                                .offset(x: gutter + width * CGFloat(position.lane), y: position.offset * rowHeight + 1)
                        }
                    }
                }
                .contentShape(Rectangle())
                .dropDestination(for: NeedDrag.self) { items, session in
                    if let item = items.first, let time = slot(at: session.location) {
                        place(item.id, time)
                    }
                    hovering = nil
                }
                .padding(.trailing, 10)
            }
            .task(id: Scale(date: day.interval.start, height: rowHeight)) {
                // Wait until the split view has laid out its detail column.
                await Task.yield()
                guard !Task.isCancelled else { return }
                let start = day.interval.start
                let morning = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: start)!
                let target = focus ?? (Calendar.current.isDateInToday(start) ? Date.now : morning)
                let index = max(0, Int(target.timeIntervalSince(start) / DayPlan.slot) - (focus == nil ? 1 : 2))
                if day.slots.indices.contains(index) { proxy.scrollTo(day.slots[index], anchor: .top) }
            }
            .onChange(of: focus) { _, time in
                if let time, let slot = day.slots.last(where: { $0 <= time }) {
                    proxy.scrollTo(slot)
                }
            }
        }
    }

    private func slot(at point: CGPoint) -> Date? {
        let index = Int(floor(point.y / rowHeight))
        return day.slots.indices.contains(index) ? day.slots[index] : nil
    }

    private func slot(_ time: Date, occupied: Bool) -> some View {
        let highlighted = hovering == time || pointer == time
        let hour = Calendar.current.component(.minute, from: time) == 0
        let past = time.addingTimeInterval(DayPlan.slot) <= .now
        return Button {
            place(selection, time)
        } label: {
            HStack(alignment: .top, spacing: 0) {
                Text(time, style: .time)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(hour ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.trailing, 8)
                    .frame(width: gutter, alignment: .trailing)
                    .padding(.top, 2)
                Rectangle().fill(.primary.opacity(hour ? 0.13 : 0.06)).frame(height: 1)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .overlay(alignment: .leading) {
                        if highlighted && !occupied {
                            Text(selection == nil ? "Choose a need" : "Place here")
                                .font(.caption.weight(.medium)).foregroundStyle(.tint).padding(.leading, 10)
                        }
                    }
            }
            .frame(height: rowHeight)
            .background(highlighted ? Color.accentColor.opacity(0.12) : past ? Color.secondary.opacity(0.06) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .needDrop(at: time, target: $hovering, place: place)
        .accessibilityHidden(occupied)
        .onHover { inside in
            if inside { pointer = time } else if pointer == time { pointer = nil }
        }
        .accessibilityLabel("Plan at \(time.formatted(date: .omitted, time: .shortened))")
        .accessibilityIdentifier("slot-\(Calendar.current.component(.hour, from: time))-\(Calendar.current.component(.minute, from: time))")
    }

    @ViewBuilder private func blockButton(_ block: DayPlan.Block) -> some View {
        let selected = selection != nil && selection == block.needID
        let color = block.needID != nil ? Color.accentColor : Color(hexString: block.colorHex) ?? .purple
        let event = block.needID == nil
        let button = Button {
            inspect(block)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: event ? "calendar" : "circle.dotted")
                    .foregroundStyle(selected ? .white : color).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(block.title)
                        .lineLimit(event ? 2 : 1)
                        .minimumScaleFactor(0.86)
                    if event && block.interval.duration >= 2700 {
                        Text((block.interval.start..<block.interval.end).formatted(.interval.hour().minute()))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if !event {
                    Image(systemName: "arrow.up.and.down").font(.caption)
                        .foregroundStyle(selected ? .white : .secondary).accessibilityHidden(true)
                }
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? color : event ? Color.secondary.opacity(0.09) : color.opacity(0.12))
            .background(.background)
            .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 4) }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay { if selected { RoundedRectangle(cornerRadius: 8).stroke(color, lineWidth: 1.5) } }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(block.needID == nil ? "calendar-event" : "planned-need")
        .accessibilityLabel(block.title)
        .accessibilityValue((block.interval.start..<block.interval.end).formatted(.interval.hour().minute()))
        if let id = block.needID {
            button.draggable(NeedDrag(id: id)) { Text(block.title).padding(8).background(.regularMaterial) }
        } else {
            button
        }
    }
}

extension View {
    /// Per-target feedback also works on iOS 26, which doesn't expose
    /// continuous drop-session updates.
    func needDrop(at date: Date, target: Binding<Date?>,
                  place: @escaping (String, Date) -> Void) -> some View {
        dropDestination(for: NeedDrag.self) { items, _ in
            guard let need = items.first else { return false }
            target.wrappedValue = nil
            place(need.id, date)
            return true
        } isTargeted: { inside in
            if inside { target.wrappedValue = date }
            else if target.wrappedValue == date { target.wrappedValue = nil }
        }
    }
}
