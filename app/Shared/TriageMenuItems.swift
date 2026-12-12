import InboxCore
import SwiftUI

/// Menu body shared by the iOS row context menu and the Mac context/title
/// menus: primary verb + Snooze submenu, all rendered from TriageAction so
/// every surface stays in step.
struct TriageMenuItems: View {
    let state: NeedState
    let perform: (TriageAction) -> Void

    var body: some View {
        let primary = TriageAction.primary(for: state)
        Button("\(primary.label) need", systemImage: primary.symbol) {
            perform(primary)
        }
        Menu("Snooze") {
            SnoozeOptions(perform: perform)
        }
    }
}

struct SnoozeOptions: View {
    let perform: (TriageAction) -> Void

    var body: some View {
        ForEach(InboxEngine().snoozeOptions(from: .now), id: \.preset) { option in
            Button {
                perform(.snooze(option.preset))
            } label: {
                Label(option.preset.label, systemImage: "clock")
                Text(option.date, format: .dateTime.weekday().month().day())
            }
        }
        Divider()
        Button(TriageAction.snoozePickDate.label, systemImage: "calendar") {
            perform(.snoozePickDate)
        }
    }
}
