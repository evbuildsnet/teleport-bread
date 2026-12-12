import InboxCore
import SwiftUI

struct NeedPicker: View {
    @Environment(\.dismiss) private var dismiss
    let time: Date
    let needs: [ReminderSnapshot]
    let pick: (String) -> Void
    @State private var query = ""

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(time.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal)
            TextField("Find a need", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal)
            let matches = needs.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
            if matches.isEmpty {
                ContentUnavailableView("No matching needs", systemImage: "tray")
            } else {
                List(matches) { need in
                    Button {
                        pick(need.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(need.title).foregroundStyle(.primary)
                            if let scheduled = need.scheduledAt {
                                Text("Move from \(scheduled.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
            }
        }
        .padding(.top, 22)
        #if os(macOS)
        .frame(width: 400, height: 460)
        #endif
        #if os(iOS)
        .presentationBackground(Color(uiColor: .systemBackground))
        #endif
        .presentationDetents([.medium, .large])
    }
}

struct TimeEditor: View {
    @Environment(\.dismiss) private var dismiss
    let need: ReminderSnapshot
    let initial: Date
    let showOpen: Bool
    let save: (Date?) -> Void
    let open: () -> Void
    @State private var time = Date.now

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Schedule") { save(time) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            Text(need.title).font(.headline).lineLimit(3)
            DatePicker("Starts", selection: $time, displayedComponents: [.date, .hourAndMinute])
            Text("30 minutes · Saved in Reminders").font(.footnote).foregroundStyle(.secondary)
            if need.scheduledAt != nil {
                Divider()
                HStack {
                    Button("Remove time") { save(nil) }
                    Spacer()
                    if showOpen { Button("Open need", action: open) }
                }
            }
        }
        .padding(22)
        .onAppear { time = initial }
        #if os(macOS)
        .frame(width: 400)
        #endif
        #if os(iOS)
        .presentationBackground(Color(uiColor: .systemBackground))
        #endif
        .presentationDetents([.medium, .large])
    }
}
