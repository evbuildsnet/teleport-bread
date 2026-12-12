import Combine
import EventKit
import InboxCore
import SwiftUI

/// A single day at full scale, with an agenda for scanning the whole week.
struct PlannerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Bindable var planner: PlannerModel
    let selected: ReminderSnapshot?
    let openNeed: (String) -> Void
    @State private var sheet: Sheet?
    @State private var conflict: Proposal?
    @State private var saving = false
    @State private var showAccess = false
    @State private var expandedDay: Date?
    @State private var dropDay: Date?
    @State private var dropTime: Date?

    private enum Sheet: Identifiable {
        case choose(Date)
        case edit(ReminderSnapshot, Date)
        case event(DayPlan.Block)
        var id: String {
            switch self {
            case .choose: "choose"
            case .edit(let need, _): need.id
            case .event(let event): event.id
            }
        }
    }

    private struct Proposal {
        let need: ReminderSnapshot
        let date: Date
        let reason: String
    }

    private var needs: [ReminderSnapshot] { model.inbox + model.snoozed }
    private var blocks: [DayPlan.Block] {
        (planner.events + needs.compactMap(DayPlan.Block.init(need:))).sorted { $0.interval.start < $1.interval.start }
    }
    private var day: DayPlan { DayPlan(day: planner.day) }

    private var content: some View {
        let items = blocks
        let plan = day
        return VStack(spacing: 0) {
            header
            dayStrip(items)
            Divider()
            if planner.weekView {
                agenda(items)
            } else {
                let today = items.filter { $0.overlaps(plan.interval) }
                let allDay = today.filter { $0.allDay && ($0.needID == nil || $0.needID != selected?.id) }
                if !allDay.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            Text("All day").foregroundStyle(.secondary)
                            ForEach(allDay) { item in
                                let button = Button { inspect(item) } label: {
                                    Label(item.title, systemImage: item.needID == nil ? "calendar" : "circle.dotted")
                                        .lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                                }
                                .buttonStyle(.bordered)
                                if let id = item.needID {
                                    button.draggable(NeedDrag(id: id))
                                } else {
                                    button
                                }
                            }
                        }.font(.footnote).padding(.horizontal, 12).padding(.vertical, 4)
                    }
                }
                PlannerTimeline(day: plan, blocks: today, selection: selected?.id,
                                focus: selected?.scheduledAt.flatMap { sameDay($0) ? $0 : nil },
                                place: place, inspect: inspect)
            }
            Divider()
            footer
        }
        .buttonStyle(.plain)
        .task(id: planner.week) { await planner.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await planner.refresh() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            Task { await planner.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)) { _ in
                Task { await planner.refresh() }
            }
        .onChange(of: selected?.id, initial: true) { _, _ in
            if let time = selected?.scheduledAt {
                planner.day = Calendar.current.startOfDay(for: time)
            }
        }
    }

    var body: some View {
        content
            .sheet(item: $sheet, content: sheetBody)
            .alert("Schedule anyway?", isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } }),
                   presenting: conflict) { change in
                Button("Schedule") { save(change.need.id, change.date) }
                Button("Cancel", role: .cancel) {}
            } message: { change in
                Text("“\(change.need.title)” overlaps “\(change.reason)” on \(change.date.formatted(date: .abbreviated, time: .shortened)).")
            }
            .alert("Calendar unavailable", isPresented: $showAccess) {
                Button("Open Settings") {
                    #if os(iOS)
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    #else
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { openURL(url) }
                    #endif
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Allow full calendar access in Privacy & Security to see events. You can still schedule needs.") }
            .alert("Couldn’t update the planner", isPresented: Binding(
                get: { planner.error != nil }, set: { if !$0 { planner.error = nil } }
            )) { Button("OK") {} } message: { Text(planner.error ?? "") }
    }

    @ViewBuilder private func sheetBody(_ item: Sheet) -> some View {
        switch item {
        case .choose(let time):
            NeedPicker(time: time, needs: needs) { id in
                sheet = nil
                place(id, time)
            }
        case .edit(let need, let date):
            TimeEditor(need: need, initial: date, showOpen: selected?.id != need.id) { time in
                sheet = nil
                if let time { place(need.id, time) } else { save(need.id, nil) }
            } open: {
                sheet = nil
                openNeed(need.id)
            }
        case .event(let event):
            VStack(alignment: .leading, spacing: 16) {
                Text(event.title).font(.title2.bold())
                Text(event.allDay ? "All day" : (event.interval.start..<event.interval.end).formatted(.interval.month().day().hour().minute()))
                Button("Done") { sheet = nil }.buttonStyle(.borderedProminent)
            }
            .padding(24)
            .frame(minWidth: 260)
            .presentationDetents([.medium, .large])
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Button { planner.step(-1) } label: { icon("chevron.left") }
                .accessibilityLabel("Previous week")
            Text(planner.day.formatted(.dateTime.month(.abbreviated).year()))
                .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            Button { planner.step(1) } label: { icon("chevron.right") }
                .accessibilityLabel("Next week")
            Spacer(minLength: 2)
            Button("Today") { planner.show(.now) }
                .font(.subheadline.weight(.medium)).foregroundStyle(.tint)
                .frame(minHeight: 44)
            Picker("Calendar view", selection: $planner.weekView) {
                Text("Day").tag(false)
                Text("Week").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 118)
            .padding(.horizontal, 10)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.body.weight(.medium))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func sameDay(_ date: Date) -> Bool { Calendar.current.isDate(date, inSameDayAs: planner.day) }

    private func dayStrip(_ items: [DayPlan.Block]) -> some View {
        HStack(spacing: 0) {
            ForEach(planner.days, id: \.self) { date in
                let active = sameDay(date)
                let range = DayPlan(day: date).interval
                let hasPlans = items.contains { $0.overlaps(range) }
                Button {
                    planner.show(date)
                } label: {
                    VStack(spacing: 3) {
                        Text(date, format: .dateTime.weekday(.abbreviated))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(date, format: .dateTime.day())
                            .font(.body.weight(.medium).monospacedDigit())
                            .foregroundStyle(active ? Color.white : Calendar.current.isDateInToday(date) ? .accentColor : .primary)
                            .frame(minWidth: 30, minHeight: 30)
                            .background(active ? Color.accentColor : Color.clear, in: Circle())
                        Circle().fill(hasPlans ? Color.accentColor : .clear).frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .background(dropDay == date ? Color.accentColor.opacity(0.16) : .clear,
                                in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .trackDrop { session in
                    switch session.phase {
                    case .entering, .active: dropDay = date
                    default: if dropDay == date { dropDay = nil }
                    }
                }
                .dropDestination(for: NeedDrag.self) { items, _ in
                    dropDay = nil
                    guard let id = items.first?.id, let need = model.snapshot(id: id),
                          !need.isCompleted else { return }
                    if let time = need.scheduledAt {
                        let calendar = Calendar.current
                        let at = calendar.date(bySettingHour: calendar.component(.hour, from: time),
                                               minute: calendar.component(.minute, from: time), second: 0, of: date)
                        if let at, calendar.isDate(at, inSameDayAs: date) { place(id, at) }
                    } else {
                        // Don't guess a time for an untimed need. Show the
                        // destination day so one tap picks the exact slot.
                        openNeed(id)
                        planner.show(date)
                    }
                }
                .accessibilityIdentifier(Calendar.current.isDateInTomorrow(date) ? "planner-tomorrow" : "day-\(date.timeIntervalSinceReferenceDate)")
                .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).month().day()))
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.horizontal, 5)
        .padding(.bottom, 8)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func agenda(_ items: [DayPlan.Block]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(planner.days, id: \.self) { date in
                    let plan = DayPlan(day: date)
                    let rows = items.filter { $0.overlaps(plan.interval) }
                    let openings = plan.openings(among: rows, after: .now)
                    Button {
                        planner.show(date)
                    } label: {
                        HStack {
                            Text(date, format: .dateTime.weekday(.wide).month().day()).font(.headline)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    ForEach(rows) { item in
                        agendaRow(item, on: date)
                    }
                    if !openings.isEmpty {
                        freeTimes(openings, day: date)
                    }
                    Divider()
                }
            }.padding(.horizontal, 14)
        }
    }

    @ViewBuilder private func agendaRow(_ item: DayPlan.Block, on date: Date) -> some View {
        let active = item.needID != nil && item.needID == selected?.id
        let button = Button { inspect(item) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    if item.allDay {
                        Text("All day")
                    } else {
                        Text(max(item.interval.start, date), style: .time)
                        if item.needID == nil { Text(item.interval.end, style: .time) }
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 62, alignment: .leading)
                Image(systemName: item.needID == nil ? "calendar" : "circle.dotted")
                    .foregroundStyle(Color(hexString: item.colorHex) ?? .accentColor)
                Text(item.title).font(.subheadline).lineLimit(2)
                    .fontWeight(active ? .semibold : .regular)
                Spacer(minLength: 0)
                if item.needID != nil {
                    Image(systemName: "arrow.up.and.down")
                        .font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 6)
            .background(active ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        if let id = item.needID {
            button.draggable(NeedDrag(id: id)) { Text(item.title).padding(8).background(.regularMaterial) }
        } else {
            button
        }
    }

    private func freeTimes(_ openings: [Date], day: Date) -> some View {
        let suggestions = DayPlan.suggestions(from: openings)
        let expanded = expandedDay == day
        return HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                if expanded || suggestions.isEmpty {
                    ForEach([0, 12, 18], id: \.self) { hour in
                        let end = hour == 0 ? 12 : hour == 12 ? 18 : 24
                        let group = openings.filter { (hour..<end).contains(Calendar.current.component(.hour, from: $0)) }
                        if !group.isEmpty {
                            Text(hour == 0 ? "Morning" : hour == 12 ? "Afternoon" : "Evening")
                                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            timeGrid(group)
                        }
                    }
                } else {
                    timeGrid(suggestions)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            if !suggestions.isEmpty && openings.count > suggestions.count {
                Button { expandedDay = expanded ? nil : day } label: {
                    icon(expanded ? "chevron.up" : "ellipsis")
                }
                .fixedSize()
                .accessibilityLabel(expanded ? "Fewer times" : "All free times")
                .help(expanded ? "Fewer times" : "All free times")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func timeGrid(_ times: [Date]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 4)], spacing: 1) {
            ForEach(times, id: \.self) { time in
                Button {
                    place(selected?.id, time)
                } label: {
                    Text(time, style: .time)
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(.tint)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(Color.accentColor.opacity(0.09), in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .trackDrop { session in
                    switch session.phase {
                    case .entering, .active: dropTime = time
                    default: if dropTime == time { dropTime = nil }
                    }
                }
                .dropDestination(for: NeedDrag.self) { payload, _ in
                    dropTime = nil
                    if let first = payload.first { place(first.id, time) }
                }
                .accessibilityLabel("Plan at \(time.formatted(date: .abbreviated, time: .shortened))")
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if planner.access != .fullAccess {
                Button {
                    if planner.access == .denied || planner.access == .restricted {
                        showAccess = true
                    } else {
                        Task { await planner.connect() }
                    }
                } label: {
                    Label("Show events", systemImage: "calendar.badge.plus")
                        .font(.footnote.weight(.medium)).foregroundStyle(.tint)
                        .frame(minHeight: 44)
                }
                .help("Show events from Apple Calendar")
            }
            if planner.access == .fullAccess {
                Text(hint).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if saving {
                ProgressView().controlSize(.small)
            } else if let selected {
                Button {
                    sheet = .edit(selected, selected.scheduledAt ?? suggestedTime)
                } label: {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(selected.scheduledAt == nil ? "Set time" : "Edit time")
                            .font(.footnote.weight(.medium)).foregroundStyle(.tint)
                        if let time = selected.scheduledAt {
                            Text(time.formatted(.dateTime.month().day().hour().minute()))
                                .foregroundStyle(.secondary).font(.caption)
                        }
                    }.frame(minHeight: 44)
                }
                .accessibilityIdentifier("edit-plan-time")
                .help("Set or clear the reminder time")
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 14)
    }

    private var hint: String {
        #if os(macOS)
        let action = "Click"
        #else
        let action = "Tap"
        #endif
        if selected == nil { return "\(action) a time to choose a need" }
        let verb = selected?.scheduledAt == nil ? "plan" : "move"
        if planner.weekView { return "\(action) a free time to \(verb) · 30 min" }
        return selected?.scheduledAt == nil ? "\(action) a 30 min slot" : "\(action) a slot or drag to a day"
    }

    private var suggestedTime: Date {
        let start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: planner.day)!
        return day.slots.first(where: { $0 >= max(start, Date.now) }) ?? start
    }

    private func inspect(_ block: DayPlan.Block) {
        if let id = block.needID, let need = model.snapshot(id: id) {
            if block.allDay {
                planner.show(block.interval.start)
                openNeed(id)
            } else {
                sheet = .edit(need, block.interval.start)
            }
        } else {
            sheet = .event(block)
        }
    }

    private func place(_ id: String?, _ date: Date) {
        guard let id else { sheet = .choose(date); return }
        guard let need = model.snapshot(id: id), !need.isCompleted, !saving else { return }
        guard date != need.scheduledAt else { return }
        saving = true
        Task {
            // The manual picker can jump outside the displayed week. Check
            // the actual target interval, including changes since loading it.
            let events = await planner.eventsForScheduling(at: date)
            let items = events + needs.compactMap(DayPlan.Block.init(need:))
            saving = false
            if let first = DayPlan.conflicts(at: date, excluding: id, in: items).first {
                conflict = Proposal(need: need, date: date, reason: first.title)
            } else {
                save(id, date)
            }
        }
    }

    private func save(_ id: String, _ date: Date?) {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await model.schedule(id, at: date)
                if let date { planner.day = Calendar.current.startOfDay(for: date) }
                openNeed(id)
            } catch {
                planner.error = "The reminder couldn’t be updated. Check access to its list and try again."
            }
        }
    }
}
