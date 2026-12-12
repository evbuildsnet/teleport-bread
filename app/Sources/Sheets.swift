import InboxCore
import SwiftUI

/// Sheet used both to create a need and to edit its title/list.
/// Create mode: Discard clears the draft; send creates; swipe-down stashes the
/// draft (see InboxView). Edit mode: Cancel and swipe-down both leave the
/// need untouched.
struct CaptureSheet: View {
    enum Mode { case create, edit }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var draft: NeedDraft
    @Binding var outcome: ComposeOutcome
    let mode: Mode
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var canSend: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var discarding: Bool { mode == .create && canSend }

    private var selectedList: ListOption? {
        model.listOptions.first { $0.id == draft.listID } ?? model.listOptions.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    // Wraps long titles; Enter still submits (a vertical-axis field
                    // would otherwise insert a newline).
                    TextField("What do you need?", text: $draft.title, axis: .vertical)
                        .lineLimit(1...6)
                        .font(.title3)
                        .focused($focused)
                        .submitLabel(mode == .create ? .send : .done)
                        .onSubmit(send)
                        .onChange(of: draft.title) { _, value in
                            guard value.contains("\n") else { return }
                            draft.title = value.replacingOccurrences(of: "\n", with: " ")
                            send()
                        }
                        .accessibilityLabel("Need title")
                        .accessibilityIdentifier("needTitleField")

                    if !model.listOptions.isEmpty {
                        Menu {
                            ForEach(model.listOptions) { option in
                                Button {
                                    draft.listID = option.id
                                } label: {
                                    if option.id == selectedList?.id {
                                        Label(option.title, systemImage: "checkmark")
                                    } else {
                                        Text(option.title)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Color(hexString: selectedList?.colorHex) ?? .accentColor)
                                    .frame(width: 10, height: 10)
                                Text(selectedList?.title ?? "")
                                    .lineLimit(2)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .tint(.primary)
                        .accessibilityLabel("Save to list")
                        .accessibilityValue(selectedList?.title ?? "")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle(mode == .create ? "New need" : "Edit need")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(discarding ? "Discard" : "Cancel", role: discarding ? .destructive : .cancel) {
                        outcome = .discarded
                        dismiss()
                    }
                }
                let confirmation = ToolbarItem(placement: .confirmationAction) {
                    Button(action: send) {
                        Image(systemName: mode == .create ? "arrow.up" : "checkmark")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSend)
                    .accessibilityLabel(mode == .create ? "Create need" : "Save need")
                }
                // Keep both sheet actions in the header, clear of the camera.
                #if compiler(>=6.4)
                if #available(iOS 27.1, *) {
                    confirmation.axisBehavior(.horizontalOnly)
                } else {
                    confirmation
                }
                #else
                confirmation
                #endif
            }
            .onAppear { focused = true }
        }
        .presentationBackground(Color(uiColor: .systemBackground))
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(200)])
        .presentationDragIndicator(.visible)
    }

    private func send() {
        guard canSend else { return }
        outcome = .sent
        dismiss()
    }
}

struct FilterSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Button {
                    model.selectedListIDs = nil
                } label: {
                    HStack {
                        Text("All lists").foregroundStyle(.primary)
                        Spacer()
                        if model.selectedListIDs == nil {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                }
                ForEach(model.listOptions) { list in
                    Button {
                        model.toggleList(list.id)
                    } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(Color(hexString: list.colorHex) ?? .accentColor)
                                .frame(width: 10, height: 10)
                            Text(list.title).foregroundStyle(.primary)
                            Spacer()
                            if model.selectedListIDs?.contains(list.id) == true {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Filter lists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationBackground(Color(uiColor: .systemBackground))
        .presentationDetents([.medium, .large])
    }
}
