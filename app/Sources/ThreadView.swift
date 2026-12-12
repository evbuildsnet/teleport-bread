import InboxCore
import SwiftUI

/// Keep a new note and an in-progress edit independent when moving between needs.
@MainActor
final class ThreadDraft {
    let note = MessageComposer()
    let editor = MessageComposer()
    var original: String?

    var composer: MessageComposer { editor.isEditing ? editor : note }
    var isEmpty: Bool { !editor.isEditing && note.draft.isEmpty }
}

struct ThreadView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var widthClass
    let snapshot: ReminderSnapshot
    let planner: PlannerModel
    let openNeed: (String) -> Void
    @State private var planning: Bool?
    @Binding var draft: ThreadDraft?
    let searching: Bool
    let perform: (TriageAction) -> Void

    @State private var notes = ThreadDraft()
    @State private var titleOffscreen = false
    @FocusState private var inputFocused: Bool

    // Title/list edit sheet (reuses the compose sheet in edit mode).
    @State private var editing = false
    @State private var editDraft = NeedDraft(id: UUID(), title: "", listID: nil)
    @State private var editOutcome: ComposeOutcome = .dismissed

    private var state: NeedState { model.state(of: snapshot.id) ?? .inbox }

    var body: some View {
        VStack(spacing: 0) {
            if showsPlan {
                threadTitle.padding(.horizontal, 16).padding(.vertical, 6)
                Divider()
                PlannerView(planner: planner, selected: snapshot, openNeed: openNeed)
            } else {
                thread
            }
            if !searching && !showsPlan { inputBar }
        }
        .frame(maxWidth: 680)
        .navigationTitle(titleOffscreen && !showsPlan ? snapshot.title : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Edit need", systemImage: "pencil") {
                    editDraft = NeedDraft(id: UUID(), title: snapshot.title, listID: snapshot.listID)
                    editOutcome = .dismissed
                    editing = true
                }
                .keyboardShortcut("e")
                Menu("Snooze", systemImage: "clock") {
                    Section(state == .settled ? "Reopen and snooze until" : "Snooze until") {
                        SnoozeOptions(perform: perform)
                    }
                }
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            let action = ToolbarItem(placement: .primaryAction) {
                if state == .settled {
                    Button(TriageAction.unsettle.label, systemImage: TriageAction.unsettle.symbol) {
                        perform(.unsettle)
                    }
                } else {
                    Button(TriageAction.settle.label, systemImage: TriageAction.settle.symbol) {
                        perform(.settle)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            // Keep triage in reach when the Duo keyboard shortens the toolbar.
            #if compiler(>=6.4)
            if #available(iOS 27.0, *) {
                action.visibilityPriority(.high)
            } else {
                action
            }
            #else
            action
            #endif
        }
        .onAppear {
            if let draft { notes = draft }
            if planning == nil && !notes.isEmpty {
                planning = false
            } else if widthClass == .regular && planning == nil {
                planning = true
            }
        }
        .onChange(of: widthClass) { _, width in
            if width == .regular && planning == nil {
                planning = !inputFocused && !notes.editor.isEditing
            }
        }
        .onChange(of: showsPlan) { _, showing in
            if !showing && snapshot.messages.isEmpty && state != .settled {
                inputFocused = true
            }
        }
        .onChange(of: notes.isEmpty) { _, empty in
            draft = empty ? nil : notes
        }
        .sheet(isPresented: $editing, onDismiss: finishEdit) {
            CaptureSheet(draft: $editDraft, outcome: $editOutcome, mode: .edit)
        }
    }

    private var showsPlan: Bool {
        let hasRoom = widthClass == .regular || (snapshot.messages.isEmpty && heightClass != .compact)
        return state != .settled && (planning ?? hasRoom)
    }

    private var threadTitle: some View {
        HStack(spacing: 10) {
            Text(snapshot.title)
                .font((showsPlan ? Font.headline : .title2).weight(.semibold))
                .lineLimit(showsPlan ? 2 : nil)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if state != .settled {
                Button {
                    if !showsPlan { inputFocused = false }
                    planning = !showsPlan
                } label: {
                    let noteLabel = snapshot.messages.isEmpty ? "Add note" : "Notes (\(snapshot.messages.count))"
                    Label(showsPlan ? noteLabel : "Plan", systemImage: showsPlan ? "bubble.left" : "calendar")
                        .font(.subheadline.weight(.medium))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .fixedSize()
            }
        }
    }

    private var thread: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 6) {
                            threadTitle
                            if state == .snoozed, let due = snapshot.dueDate {
                                HStack(spacing: 12) {
                                    Label("Snoozed until \(snapshot.scheduledAt?.formatted(date: .abbreviated, time: .shortened) ?? due.formatted(date: .abbreviated, time: .omitted))", systemImage: "clock")
                                        .foregroundStyle(.secondary)
                                    Button {
                                        perform(.wake)
                                    } label: {
                                        Text(TriageAction.wake.label)
                                            .fontWeight(.semibold)
                                            .frame(minWidth: 44, minHeight: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .fixedSize()
                                }
                                .font(.subheadline)
                            } else {
                                NeedMetadata(snapshot: snapshot)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 12)

                        let messages = snapshot.messages
                        if messages.isEmpty && state != .settled {
                            Text("Leave a thought for your future self.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 40)
                        }
                        ForEach(Array(messages.enumerated()), id: \.offset) { index, message in
                            let editingMessage = notes.editor.editingIndex == index && notes.original == message
                            HStack(alignment: .bottom, spacing: 0) {
                                SelectableText(text: message)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(
                                        editingMessage ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.quaternary.opacity(0.5)),
                                        in: RoundedRectangle(cornerRadius: 14)
                                    )
                                Menu {
                                    Button {
                                        notes.original = message
                                        notes.editor.beginEditing(index, message)
                                        inputFocused = true
                                    } label: {
                                        Label("Edit", systemImage: "pencil")
                                    }
                                    .disabled(notes.editor.isEditing)
                                    Button {
                                        UIPasteboard.general.string = message
                                    } label: {
                                        Label("Copy", systemImage: "doc.on.doc")
                                    }
                                    Button(role: .destructive) {
                                        Task { await model.deleteMessage(at: index, in: snapshot) }
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    .disabled(notes.editor.isEditing)
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.body.weight(.bold))
                                        .foregroundStyle(.primary.opacity(0.7))
                                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .tint(.primary)
                                .accessibilityLabel("Message actions")
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .id(index)
                        }
                    }
                    .padding(.leading, 20)
                    .padding(.trailing, 8)
                    .padding(.vertical, 16)
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top > 48
                } action: { _, scrolled in
                    titleOffscreen = scrolled
                }
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .defaultScrollAnchor(.top, for: .alignment)
                .scrollDismissesKeyboard(.interactively)
                // Tap anywhere outside the composer to put the keyboard away.
                .simultaneousGesture(TapGesture().onEnded { inputFocused = false })
                .onChange(of: snapshot.messages.count) { _, count in
                    guard count > 0 else { return }
                    withAnimation { proxy.scrollTo(count - 1, anchor: .bottom) }
                }
                .onAppear {
                    let count = snapshot.messages.count
                    guard count > 0 else { return }
                    proxy.scrollTo(count - 1, anchor: .bottom)
                }
            }

        }
    }

    private func finishEdit() {
        guard editOutcome == .sent else { return }
        Task {
            // A failed write re-opens the sheet with the edit intact rather
            // than silently reverting the title.
            if await !model.update(snapshot, title: editDraft.title, listID: editDraft.listID) {
                editOutcome = .dismissed
                editing = true
            }
        }
    }

    // Reminders stores one string. An index alone can point at a different
    // message after a sync or deletion while this thread was off screen.
    private var originalChanged: Bool {
        guard let index = notes.editor.editingIndex else { return false }
        let messages = snapshot.messages
        return !messages.indices.contains(index) || messages[index] != notes.original
    }

    private var inputBar: some View {
        @Bindable var composer = notes.composer
        let changed = originalChanged
        let disabled = composer.sanitizedDraft.isEmpty || changed
        let short = heightClass == .compact || (typeSize.isAccessibilitySize && inputFocused)
        return VStack(spacing: 0) {
            if composer.isEditing {
                HStack {
                    if changed {
                        Text("Note changed")
                        Button("Copy edit") { UIPasteboard.general.string = composer.draft }
                            .frame(minHeight: 44)
                    } else {
                        Label("Editing note", systemImage: "pencil")
                    }
                    Spacer()
                    Button {
                        composer.cancelEditing()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Cancel editing")
                    .keyboardShortcut(.cancelAction)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 4) {
                TextField("Message to your future self", text: $composer.draft,
                          prompt: Text("Add a note").foregroundColor(Color(uiColor: .secondaryLabel)), axis: .vertical)
                    .accessibilityIdentifier("noteField")
                    .lineLimit(1...(short ? 2 : 5))
                    .focused($inputFocused)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                Button {
                    composer.send(to: snapshot, via: model)
                } label: {
                    Image(systemName: composer.isEditing ? "checkmark" : "arrow.up")
                        .font(.body.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(width: 36, height: 36)
                        .background(disabled ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.tint), in: Circle())
                        .foregroundStyle(disabled ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .accessibilityLabel(composer.isEditing ? "Save message" : "Append message")
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}
