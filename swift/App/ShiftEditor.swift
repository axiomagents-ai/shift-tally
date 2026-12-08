import Foundation
import SwiftUI
import ShiftTallyCore

struct EditRequest: Identifiable {
    let id = UUID()
    let shift: Shift?
    let seedEnd: Date
}

@MainActor
struct ShiftEditor: View {
    @ObservedObject var store: ShiftStore
    let request: EditRequest
    let workCalendar: WorkCalendar
    let onSave: (Date, Date?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ShiftDraft
    @State private var errorMessage: String?
    @State private var confirmRemoval = false

    init(
        store: ShiftStore, request: EditRequest, workCalendar: WorkCalendar,
        onSave: @escaping (Date, Date?) -> Void
    ) {
        _store = ObservedObject(wrappedValue: store)
        self.request = request
        self.workCalendar = workCalendar
        self.onSave = onSave
        _draft = State(initialValue: ShiftDraft(request))
    }

    var body: some View {
        let zone = workCalendar.calendar.timeZone
        NavigationStack {
            Form {
                Section {
                    TimestampField("Clock in", date: $draft.start, workCalendar: workCalendar)
                    if let shift = request.shift, shift.end == nil {
                        Toggle("Set clock-out time", isOn: $draft.hasEnd)
                    }
                    if draft.hasEnd {
                        TimestampField("Clock out", date: $draft.end, workCalendar: workCalendar)
                    }
                } header: {
                    Text("Shift times")
                } footer: {
                    Text("Times shown in " + (zone.localizedName(for: .generic, locale: .current) ?? zone.identifier) + ".")
                }

                Section {
                    if draft.breaks.isEmpty {
                        Text("No unpaid breaks")
                            .foregroundStyle(Palette.muted)
                    }
                    Button("Add break", systemImage: "plus.circle", action: addBreak)
                } header: {
                    Text("Unpaid breaks")
                }

                ForEach($draft.breaks) { $pause in
                    Section {
                        TimestampField("Break start", date: $pause.start, workCalendar: workCalendar)
                        if pause.canStayOpen && !draft.hasEnd {
                            Toggle("Still on break", isOn: $pause.isOpen)
                        }
                        if draft.hasEnd || !pause.isOpen {
                            TimestampField("Break end", date: $pause.end, workCalendar: workCalendar)
                        }
                        Button("Remove break", role: .destructive) {
                            let id = pause.id
                            draft.breaks.removeAll { $0.id == id }
                        }
                    }
                }

                if request.shift?.end != nil {
                    Button("Remove shift…", role: .destructive) { confirmRemoval = true }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.canvas.ignoresSafeArea())
            .environment(\.calendar, workCalendar.calendar)
            .environment(\.timeZone, zone)
            .navigationTitle(request.shift == nil ? "Add missed shift" : "Correct shift")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .fontWeight(.semibold)
                }
            }
        }
        .alert("Check this shift", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("Remove this shift?", isPresented: $confirmRemoval) {
            Button("Remove shift", role: .destructive, action: removeShift)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can undo this until the next saved change.")
        }
    }

    private func addBreak() {
        let now = Date()
        let limit = draft.hasEnd ? min(draft.end, now) : now
        guard let gap = draft.firstBreakGap(endingAt: limit) else {
            errorMessage = "There’s no available time for another break. Adjust the shift times or an existing break first."
            return
        }
        let start = gap.start.addingTimeInterval(min(15 * 60, gap.duration / 4))
        let end = min(gap.end, start.addingTimeInterval(30 * 60))
        draft.breaks.append(BreakDraft(start: start, end: end))
    }

    private func save() {
        do {
            let now = Date()
            let end = draft.hasEnd ? draft.end : nil
            let breaks = draft.breaks.map { pause in
                WorkBreak(id: pause.id, start: pause.start, end: pause.isOpen && !draft.hasEnd ? nil : pause.end)
            }
            try store.change(undoTitle: request.shift == nil ? "Undo added shift" : "Undo correction") { ledger in
                if let shift = request.shift {
                    guard ledger.shifts.first(where: { $0.id == shift.id }) == shift else {
                        throw ShiftStore.StorageError.changed
                    }
                    try ledger.correctShift(id: shift.id, start: draft.start, end: end, breaks: breaks, now: now)
                } else {
                    try ledger.addManualShift(start: draft.start, end: draft.end, breaks: breaks, now: now)
                }
            }
            onSave(draft.start, end)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func removeShift() {
        guard let shift = request.shift else { return }
        do {
            try store.change(undoTitle: "Undo removed shift") { ledger in
                guard ledger.shifts.first(where: { $0.id == shift.id }) == shift else {
                    throw ShiftStore.StorageError.changed
                }
                try ledger.removeCompletedShift(id: shift.id)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct TimestampField: View {
    let title: String
    @Binding var date: Date
    let workCalendar: WorkCalendar

    init(_ title: String, date: Binding<Date>, workCalendar: WorkCalendar) {
        self.title = title
        _date = date
        self.workCalendar = workCalendar
    }

    var body: some View {
        let zone = workCalendar.calendar.timeZone
        VStack(alignment: .leading, spacing: 7) {
            DatePicker(title, selection: $date, displayedComponents: [.date, .hourAndMinute])
            if let repeated = workCalendar.repeatedOccurrences(of: date) {
                Picker("Occurrence", selection: Binding(
                    get: { date.timeIntervalSince(repeated.start) > repeated.duration / 2 },
                    set: { date = $0 ? repeated.end : repeated.start }
                )) {
                    Text("First · " + utcOffset(repeated.start, zone: zone)).tag(false)
                    Text("Second · " + utcOffset(repeated.end, zone: zone)).tag(true)
                }
                .accessibilityLabel(Text(title + " occurrence"))
            } else {
                Text(utcOffset(date, zone: zone))
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
        }
    }
}

private struct ShiftDraft {
    var start: Date
    var end: Date
    var hasEnd: Bool
    var breaks: [BreakDraft]

    init(_ request: EditRequest) {
        start = request.shift?.start ?? request.seedEnd.addingTimeInterval(-3600)
        end = request.shift?.end ?? request.seedEnd
        hasEnd = request.shift == nil || request.shift?.end != nil
        breaks = request.shift?.breaks.map { pause in
            BreakDraft(
                id: pause.id, start: pause.start, end: pause.end ?? max(pause.start, request.seedEnd),
                isOpen: pause.end == nil
            )
        } ?? []
    }

    func firstBreakGap(endingAt limit: Date) -> DateInterval? {
        guard start < limit else { return nil }
        var cursor = start
        for pause in breaks.sorted(by: { $0.start < $1.start }) {
            let next = min(pause.start, limit)
            if cursor < next { return DateInterval(start: cursor, end: next) }
            cursor = max(cursor, pause.isOpen && !hasEnd ? limit : pause.end)
        }
        return cursor < limit ? DateInterval(start: cursor, end: limit) : nil
    }
}

private struct BreakDraft: Identifiable {
    let id: UUID
    let canStayOpen: Bool
    var start: Date
    var end: Date
    var isOpen: Bool

    init(id: UUID = UUID(), start: Date, end: Date, isOpen: Bool = false) {
        self.id = id
        self.start = start
        self.end = end
        self.isOpen = isOpen
        canStayOpen = isOpen
    }
}
