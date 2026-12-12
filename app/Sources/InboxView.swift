import InboxCore
import SwiftUI

struct InboxView: View {
    @Environment(AppModel.self) private var model

    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var planner = PlannerModel()
    @State private var showCalendar = false
    @State private var selection: String?
    @FocusState private var searchFocused: Bool
    @State private var noteDrafts: [String: ThreadDraft] = [:]
    @State private var snoozeTarget: ReminderSnapshot?
    @State private var datePickTarget: ReminderSnapshot?
    @State private var showFilter = false
    @State private var snoozedExpanded = false
    @State private var settledExpanded = false
    /// Deliberately smaller first page than Mac's 10: a phone screen.
    @State private var settledShown = 5

    // Compose sheet state. `composeOutcome` distinguishes an explicit
    // send/discard from a swipe-down, which stashes the draft.
    @State private var composing = false
    @State private var draft = NeedDraft(id: UUID(), title: "", listID: nil)
    @State private var composeOutcome: ComposeOutcome = .dismissed

    // Pull-down-to-add: overscroll distance drives the hint; releasing past
    // the threshold opens the compose sheet.
    @State private var pullProgress: Double = 0
    @State private var pullArmed = false
    private let pullThreshold: CGFloat = 96

    private var drafts: [NeedDraft] { model.visibleDrafts }
    private var inbox: [ReminderSnapshot] { model.visibleInbox }
    private var snoozed: [ReminderSnapshot] { model.visibleSnoozed }
    private var settled: [ReminderSnapshot] { model.visibleSettled }
    private var nothingMatches: Bool {
        drafts.isEmpty && inbox.isEmpty && snoozed.isEmpty && settled.isEmpty
    }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(drafts) { draftRow($0) }
                inboxSection
                if !snoozed.isEmpty {
                    collapsible("Snoozed (\(snoozed.count))", isExpanded: $snoozedExpanded, tint: .accentColor) {
                        ForEach(snoozed) { row($0, in: .snoozed) }
                    }
                }
                if !settled.isEmpty {
                    collapsible("Settled", isExpanded: $settledExpanded, tint: .secondary) {
                        ForEach(settled.prefix(settledShown)) { row($0, in: .settled) }
                        if settled.count > settledShown {
                            showMore
                        }
                    }
                }
            }
            .listStyle(.plain)
            .safeAreaInset(edge: .top, spacing: 0) { VersionBanner() }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, -(geometry.contentOffset.y + geometry.contentInsets.top))
            } action: { _, overscroll in
                pullProgress = min(1, overscroll / pullThreshold)
                pullArmed = overscroll >= pullThreshold
            }
            .onScrollPhaseChange { previous, next in
                guard previous == .interacting, next != .interacting, pullArmed else { return }
                pullArmed = false
                compose(model.newDraft())
            }
            .overlay(alignment: .top) { pullHint }
            .sensoryFeedback(.impact(weight: .light), trigger: pullArmed) { _, armed in armed }
            .navigationTitle("Inbox")
            .toolbarTitleDisplayMode(widthClass == .regular ? .inline : .inlineLarge)
            .navigationSplitViewColumnWidth(min: 300, ideal: 380, max: 480)
            // Changing search placement during a fold can leave a query active
            // with no field to clear it. Let the system place the same field.
            .searchable(text: $model.searchText, prompt: "Search")
            .searchFocused($searchFocused)
            .onChange(of: selection) { _, id in
                if id != nil { searchFocused = false }
            }
            .toolbar { inboxToolbar }
        } detail: {
            if let selection, let snapshot = model.snapshot(id: selection),
               widthClass == .compact || model.matchesSearch(snapshot) {
                ThreadView(
                    snapshot: snapshot, planner: planner, openNeed: { self.selection = $0 },
                    draft: $noteDrafts[selection],
                    searching: widthClass == .regular && searchFocused
                ) {
                    perform($0, on: snapshot)
                }
                .id(selection)
            } else if model.isSearching && !nothingMatches {
                ContentUnavailableView("Select a result", systemImage: "magnifyingglass")
            } else {
                PlannerView(planner: planner, selected: nil) { selection = $0 }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: selection.flatMap { model.state(of: $0) }) { _, state in
            if widthClass == .regular && state == .snoozed { snoozedExpanded = true }
        }
        .onChange(of: selection.flatMap { model.snapshot(id: $0) }) { _, current in
            if current == nil { selection = nil }
        }
        .sheet(isPresented: $composing, onDismiss: finishCompose) {
            CaptureSheet(draft: $draft, outcome: $composeOutcome, mode: .create)
        }
        .sheet(isPresented: $showCalendar) {
            NavigationStack {
                PlannerView(planner: planner, selected: nil) { id in
                    showCalendar = false
                    selection = id
                }
                .navigationTitle("Calendar")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showCalendar = false }
                    }
                }
            }
        }
        .sheet(isPresented: $showFilter) { FilterSheet() }
        .confirmationDialog(
            "Snooze until",
            isPresented: Binding(
                get: { snoozeTarget != nil },
                set: { if !$0 { snoozeTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            // A confirmation dialog needs plain text labels. Menu subtitles
            // produce duplicate accessibility buttons here.
            ForEach(InboxEngine().snoozeOptions(from: .now), id: \.preset) { option in
                Button(option.preset.label) {
                    if let target = snoozeTarget { perform(.snooze(option.preset), on: target) }
                }
            }
            Button(TriageAction.snoozePickDate.label) {
                datePickTarget = snoozeTarget
            }
        }
        .sheet(item: $datePickTarget) { target in
            SnoozeDateSheet { date in
                Task { await model.snooze(target, until: date) }
            }
        }
        .sensoryFeedback(.success, trigger: model.triageCount)
    }

    @ToolbarContentBuilder private var inboxToolbar: some ToolbarContent {
        if widthClass == .regular {
            ToolbarItemGroup(placement: .primaryAction) {
                filterButton
                newButton
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Calendar", systemImage: "calendar") { showCalendar = true }
            }
            ToolbarItem(placement: .bottomBar) { filterButton }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { newButton }
        }
    }

    private var newButton: some View {
        Button("New need", systemImage: "square.and.pencil") {
            compose(model.newDraft())
        }
        .keyboardShortcut("n")
    }

    private var filterButton: some View {
        Button {
            showFilter = true
        } label: {
            Image(systemName: model.selectedListIDs == nil
                ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel("Filter lists")
        .accessibilityValue(model.selectedListIDs.map { "\($0.count) selected" } ?? "All lists")
    }

    /// Rides in the overscroll area: fades in with the pull, flips copy when armed.
    private var pullHint: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.and.pencil")
                .font(.title2)
            Text(pullArmed ? "Release to add a need" : "Keep pulling to add a need")
                .font(.footnote.weight(.medium))
        }
        .foregroundStyle(pullArmed ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        .padding(.top, 8)
        .accessibilityHidden(!pullArmed)
        .opacity(pullProgress)
        .scaleEffect(0.9 + 0.1 * pullProgress)
        .animation(.snappy(duration: 0.2), value: pullArmed)
        .allowsHitTesting(false)
    }

    // MARK: Compose lifecycle

    private func compose(_ target: NeedDraft) {
        draft = target
        composeOutcome = .dismissed
        composing = true
    }

    private func finishCompose() {
        switch composeOutcome {
        case .dismissed: model.stash(draft)
        case .discarded: model.discard(draft)
        case .sent: Task { await model.send(draft) }
        }
    }

    // MARK: Sections

    @ViewBuilder private var inboxSection: some View {
        if model.isSearching {
            if nothingMatches {
                ContentUnavailableView.search(text: model.searchText)
                    .listRowSeparator(.hidden)
            } else {
                inboxRows
            }
        } else if inbox.isEmpty && drafts.isEmpty {
            ContentUnavailableView(
                "All settled",
                systemImage: "checkmark.circle",
                description: Text("Nothing due. Enjoy the quiet.")
            )
            .listRowSeparator(.hidden)
        } else {
            inboxRows
        }
    }

    private var inboxRows: some View {
        let items = inbox
        let showList = items.contains { $0.listID != items.first?.listID }
        return ForEach(items) { snapshot in
            row(snapshot, in: .inbox, isLast: snapshot.id == items.last?.id, showList: showList)
        }
    }

    /// One funnel for every surface (swipe, context menu, snooze dialog).
    private func perform(_ action: TriageAction, on snapshot: ReminderSnapshot) {
        switch action {
        case .settle: Task { await model.settle(snapshot) }
        case .wake: Task { await model.wake(snapshot) }
        case .unsettle: Task { await model.unsettle(snapshot) }
        case .snooze(let preset): Task { await model.snooze(snapshot, preset) }
        case .snoozePickDate: datePickTarget = snapshot
        }
    }

    private func row(
        _ snapshot: ReminderSnapshot, in placement: NeedState,
        isLast: Bool = false, showList: Bool = true
    ) -> some View {
        let compact = placement != .inbox
        let metadata = NeedMetadata(snapshot: snapshot, showList: showList)
        return NavigationLink(value: snapshot.id) {
            VStack(alignment: .leading, spacing: 4) {
                Text(snapshot.title)
                    .font(compact ? .subheadline : .body.weight(.medium))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    .foregroundStyle(placement == .settled ? .secondary : .primary)
                metadata
            }
            .padding(.vertical, compact ? 0 : 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(snapshot.title)
            .accessibilityValue(metadata.description)
        }
        .listRowSeparator(.hidden, edges: .top)
        .listRowSeparator(compact || isLast ? .hidden : .visible, edges: .bottom)
        .listRowSeparatorTint(.primary.opacity(0.08))
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            primaryButton(for: placement, snapshot)
            if placement != .snoozed { snoozeButton(snapshot) }
        }
        .draggable(NeedDrag(id: snapshot.id)) {
            Text(snapshot.title).padding(10).background(.regularMaterial)
        }
        .contextMenu {
            TriageMenuItems(state: placement) {
                perform($0, on: snapshot)
            }
        }
    }

    private func primaryButton(for state: NeedState, _ snapshot: ReminderSnapshot) -> some View {
        let action = TriageAction.primary(for: state)
        return Button {
            perform(action, on: snapshot)
        } label: {
            Label(action.label, systemImage: action.symbol)
        }
        .tint(state == .settled ? .orange : .blue)
    }

    private func snoozeButton(_ snapshot: ReminderSnapshot) -> some View {
        Button {
            snoozeTarget = snapshot
        } label: {
            Label("Snooze", systemImage: "clock")
        }
        .tint(.indigo)
    }

    private func draftRow(_ draft: NeedDraft) -> some View {
        Button {
            compose(draft)
        } label: {
            HStack(spacing: 10) {
                Text("Draft")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.tint)
                Text(draft.title)
                    .italic()
                    .lineLimit(2)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 2)
        }
        .listRowSeparator(.hidden, edges: .top)
        .listRowSeparatorTint(.primary.opacity(0.08))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                model.discard(draft)
            } label: {
                Label("Discard", systemImage: "trash")
            }
        }
    }

    /// Text-only section control. Sections are forced open while searching
    /// so matches are never hidden behind a collapsed header.
    private func collapsible<Content: View>(
        _ title: String,
        isExpanded: Binding<Bool>,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let open = isExpanded.wrappedValue || model.isSearching
        return Group {
            Button {
                withAnimation(.snappy) { isExpanded.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                    Rectangle()
                        .fill(tint.opacity(0.35))
                        .frame(height: 1)
                    if !model.isSearching {
                        Image(systemName: open ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                    }
                }
                .foregroundStyle(tint)
                .padding(.vertical, 8)
            }
            .disabled(model.isSearching)
            .listRowSeparator(.hidden)
            if open {
                content()
            }
        }
    }

    private var showMore: some View {
        Button {
            settledShown += 25
        } label: {
            Text("Show more (\(settled.count - settledShown) hidden)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(.quaternary)
                )
        }
        .listRowSeparator(.hidden)
    }
}

/// Bottom sheet with a full-width calendar for an arbitrary snooze day.
struct SnoozeDateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onPick: (Date) -> Void
    @State private var date = InboxEngine().snoozeDate(.tomorrow, from: .now)

    var body: some View {
        NavigationStack {
            ScrollView {
                let tomorrow = InboxEngine().snoozeDate(.tomorrow, from: .now)
                DatePicker("Snooze until", selection: $date, in: tomorrow..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding(.horizontal)
            }
            .navigationTitle("Snooze until")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Snooze") {
                        onPick(date)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .presentationBackground(Color(uiColor: .systemBackground))
        .presentationDetents([.height(460), .large])
        .presentationDragIndicator(.visible)
    }
}

enum ComposeOutcome { case dismissed, discarded, sent }

#Preview("Inbox") {
    InboxView().environment(AppModel.preview()).environment(VersionGate())
}

struct NeedMetadata: View {
    let snapshot: ReminderSnapshot
    let showList: Bool
    private let count: Int

    init(snapshot: ReminderSnapshot, showList: Bool = true) {
        self.snapshot = snapshot
        self.showList = showList
        self.count = snapshot.messages.count
    }

    private var overdue: Bool {
        guard !snapshot.isCompleted, let due = snapshot.dueDate else { return false }
        return due < Calendar.current.startOfDay(for: .now)
    }

    private var date: String {
        if let time = snapshot.scheduledAt, !snapshot.isCompleted {
            return day + " · " + time.formatted(date: .omitted, time: .shortened)
        }
        return day
    }

    private var day: String {
        if snapshot.isCompleted { return "Settled" }
        guard let due = snapshot.dueDate else { return "" }
        let calendar = Calendar.current
        if calendar.isDateInToday(due) { return "Today" }
        if calendar.isDateInTomorrow(due) { return "Tomorrow" }
        if calendar.isDateInYesterday(due) { return "Yesterday" }
        let formatted = calendar.isDate(due, equalTo: .now, toGranularity: .year)
            ? due.formatted(.dateTime.month().day())
            : due.formatted(date: .abbreviated, time: .omitted)
        return due < .now ? "Due \(formatted)" : formatted
    }

    var description: String {
        var values = [date, snapshot.listTitle]
        if count > 0 { values.append(count == 1 ? "1 note" : "\(count) notes") }
        return values.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(date)
                .foregroundStyle(overdue ? Color(uiColor: .systemBrown) : .primary.opacity(0.68))
                .layoutPriority(1)
            if showList {
                Text("·")
                Text(snapshot.listTitle)
            }
            if count > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "bubble.left")
                    Text("\(count)")
                }
                .padding(.leading, 4)
                .layoutPriority(1)
            }
        }
        .lineLimit(1)
        .font(.footnote)
        .foregroundStyle(.primary.opacity(0.68))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
    }
}
