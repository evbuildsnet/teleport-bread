import InboxCore
import SwiftUI

struct ThreadView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var typeSize
    let snapshot: ReminderSnapshot
    @Binding var draft: MessageComposer?
    let perform: (TriageAction) -> Void

    @State private var newNote = MessageComposer()
    @State private var editor = MessageComposer()
    private var composer: MessageComposer { editor.isEditing ? editor : newNote }
    @State private var titleOffscreen = false
    @FocusState private var inputFocused: Bool

    // Title/list edit sheet (reuses the compose sheet in edit mode).
    @State private var editing = false
    @State private var editDraft = NeedDraft(id: UUID(), title: "", listID: nil)
    @State private var editOutcome: ComposeOutcome = .dismissed

    private var state: NeedState { model.state(of: snapshot.id) ?? .inbox }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(snapshot.title)
                                .font(.title2.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                            if state == .snoozed, let due = snapshot.dueDate {
                                Label("Snoozed until \(due.formatted(date: .abbreviated, time: .omitted))", systemImage: "clock")
                                    .font(.subheadline)
                                    .foregroundStyle(.tint)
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
                            HStack(alignment: .bottom, spacing: 0) {
                                SelectableText(text: message)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(
                                        composer.editingIndex == index ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.quaternary.opacity(0.5)),
                                        in: RoundedRectangle(cornerRadius: 14)
                                    )
                                Menu {
                                    Button {
                                        editor.beginEditing(index, message)
                                        inputFocused = true
                                    } label: {
                                        Label("Edit", systemImage: "pencil")
                                    }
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

            inputBar
        }
        .frame(maxWidth: 680)
        .navigationTitle(titleOffscreen ? snapshot.title : "")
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
                    ForEach(TriageAction.snoozeMenu) { action in
                        Button {
                            perform(action)
                        } label: {
                            Label(action.label, systemImage: action.symbol)
                            if case .snooze(let preset) = action {
                                let date = InboxEngine().snoozeDate(preset, from: .now)
                                Text(date, format: .dateTime.weekday().month().day())
                            }
                        }
                    }
                }
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                let primary = TriageAction.primary(for: state)
                if state == .inbox {
                    Button(primary.label, systemImage: primary.symbol) { perform(primary) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(primary.label) { perform(primary) }
                }
            }
        }
        .onAppear {
            if let draft { newNote = draft }
        }
        .onChange(of: newNote.draft) { _, text in
            draft = text.isEmpty ? nil : newNote
        }
        .sheet(isPresented: $editing, onDismiss: finishEdit) {
            CaptureSheet(draft: $editDraft, outcome: $editOutcome, mode: .edit)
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

    private var inputBar: some View {
        @Bindable var composer = composer
        let empty = composer.sanitizedDraft.isEmpty
        let short = heightClass == .compact || typeSize.isAccessibilitySize
        return VStack(spacing: 0) {
            if composer.isEditing {
                HStack {
                    Label("Editing note", systemImage: "pencil")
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
                        .background(empty ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.tint), in: Circle())
                        .foregroundStyle(empty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(empty)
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
