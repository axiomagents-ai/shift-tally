import CoreTransferable
import Foundation
import ShiftTallyCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ReleaseSettingsView: View {
    @ObservedObject var store: ShiftStore
    let workCalendar: WorkCalendar
    @State private var paySettings: PaySettings?
    @State private var errorMessage: String?
    @State private var askingPermission = false

    var body: some View {
        NavigationStack {
            Form {
                if let settings = store.data?.settings {
                    Section("Pay period") {
                        LabeledContent("Cycle", value: settings.cycle.title)
                        if let rate = settings.hourlyRate {
                            LabeledContent("Hourly rate", value: money(rate.amount, rate: rate))
                        }
                        Button("Edit pay settings") { paySettings = settings }
                    }

                    Section {
                        Toggle("Clock-out reminder", isOn: Binding(
                            get: { store.data?.settings.missedClockOutReminder == true },
                            set: setClockOutReminder
                        ))
                        .disabled(askingPermission)
                        if let message = store.reminderError {
                            Text(message).foregroundStyle(Palette.amber)
                        }
                    } footer: {
                        Text("One notification if your shift is still open after 12 hours.")
                    }
                }

                Section("Local log") {
                    BackupControls(store: store)
                    if let title = store.undoTitle {
                        Button(title, systemImage: "arrow.uturn.backward") {
                            do { try store.undoLastChange() } catch { errorMessage = error.localizedDescription }
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .scrollContentBackground(.hidden)
            .background(Palette.canvas.ignoresSafeArea())
        }
        .sheet(isPresented: Binding(
            get: { paySettings != nil },
            set: { if !$0 { paySettings = nil } }
        )) {
            if let paySettings {
                PaySettingsEditor(store: store, original: paySettings, workCalendar: workCalendar)
            }
        }
        .alert("Couldn’t update settings", isPresented: errorPresented($errorMessage)) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func setClockOutReminder(_ enabled: Bool) {
        guard let original = store.data?.settings else { return }
        if !enabled {
            var settings = original
            settings.missedClockOutReminder = false
            do { try store.updateSettings(settings, expected: original) }
            catch { errorMessage = error.localizedDescription }
            return
        }

        askingPermission = true
        Task {
            defer { askingPermission = false }
            do {
                guard try await MissedClockOutReminder.requestOptIn() else {
                    errorMessage = "Allow Shift Tally notifications in iPhone Settings, then try again."
                    return
                }
                var settings = original
                settings.missedClockOutReminder = true
                try store.updateSettings(settings, expected: original)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

@MainActor
private struct PaySettingsEditor: View {
    @ObservedObject var store: ShiftStore
    let original: PaySettings
    let workCalendar: WorkCalendar
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var cycle: PayCycle
    @State private var anchor: Date
    @State private var rateText: String
    @State private var currency: String
    @State private var errorMessage: String?

    init(store: ShiftStore, original: PaySettings, workCalendar: WorkCalendar) {
        _store = ObservedObject(wrappedValue: store)
        self.original = original
        self.workCalendar = workCalendar
        _cycle = State(initialValue: original.cycle)
        _anchor = State(initialValue: original.anchor.start(in: workCalendar.calendar) ?? Date())
        if let rate = original.hourlyRate {
            _rateText = State(initialValue: rate.amount.formatted(.number.grouping(.never)))
            _currency = State(initialValue: rate.currencyCode)
        } else {
            _rateText = State(initialValue: "")
            let local = Locale.current.currency?.identifier ?? "USD"
            _currency = State(initialValue: HourlyRate.currencyCodes.contains(local) ? local : "USD")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Cycle", selection: $cycle) {
                        ForEach(PayCycle.allCases) { item in Text(item.title).tag(item) }
                    }
                    if cycle != .monthly {
                        DatePicker("Known first day", selection: $anchor, displayedComponents: .date)
                    }
                } header: {
                    Text("Pay period")
                } footer: {
                    Text(cycle == .monthly ? "Periods begin on the first day of the month."
                         : "Choose the start date of any known pay period. Earlier and later periods repeat from that date.")
                }

                Section {
                    Picker("Currency", selection: $currency) {
                        ForEach(HourlyRate.currencyCodes, id: \.self) { code in Text(code).tag(code) }
                    }
                    TextField("Amount per hour", text: $rateText)
                        .keyboardType(.decimalPad)
                } header: {
                    Text("Estimated gross")
                } footer: {
                    Text("The current rate estimates every period. Leave the amount blank to hide gross estimates.")
                }
            }
            .environment(\.calendar, workCalendar.calendar)
            .environment(\.timeZone, workCalendar.calendar.timeZone)
            .navigationTitle("Pay settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
        .alert("Check pay settings", isPresented: errorPresented($errorMessage)) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func save() {
        do {
            let input = rateText.trimmingCharacters(in: .whitespacesAndNewlines)
            var settings = original
            settings.cycle = cycle
            if cycle != .monthly {
                settings.anchor = CalendarDay(containing: anchor, in: workCalendar.calendar)
            }
            if input.isEmpty {
                settings.hourlyRate = nil
            } else {
                guard let amount = parseAmount(input) else {
                    errorMessage = "Enter a nonnegative number without currency symbols or grouping separators."
                    return
                }
                settings.hourlyRate = try HourlyRate(amount: amount, currencyCode: currency)
            }
            try store.updateSettings(settings, expected: original)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func parseAmount(_ input: String) -> Decimal? {
        let fields = input.components(separatedBy: locale.decimalSeparator ?? ".")
        guard fields.count <= 2 else { return nil }
        let digits = fields.map { field in field.compactMap(\.wholeNumberValue) }
        guard digits.joined().count > 0,
              zip(fields, digits).allSatisfy({ $0.0.count == $0.1.count }),
              digits.joined().allSatisfy({ (0...9).contains($0) }) else { return nil }
        let normalized = digits.map { $0.map { String($0) }.joined() }.joined(separator: ".")
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }
}

@MainActor
struct BackupControls: View {
    @ObservedObject var store: ShiftStore
    @State private var exportOpen = false
    @State private var importOpen = false
    @State private var document: BackupDocument?
    @State private var restorePlan: RestorePlan?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.data != nil {
                Button("Save backup to Files", systemImage: "tray.and.arrow.down", action: exportBackup)
            }
            Button("Restore backup…", systemImage: "arrow.counterclockwise") { importOpen = true }
            Text("A backup includes shift and break records and pay settings. Keep it somewhere private.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
        }
        .buttonStyle(.borderless)
        .fileExporter(
            isPresented: $exportOpen, document: document, contentType: .json, defaultFilename: "Shift-Tally-Backup"
        ) { result in
            if case let .failure(error) = result { errorMessage = error.localizedDescription }
        }
        .fileImporter(isPresented: $importOpen, allowedContentTypes: [.json], onCompletion: readBackup)
        .alert("Replace this log?", isPresented: Binding(
            get: { restorePlan != nil },
            set: { if !$0 { restorePlan = nil } }
        ), presenting: restorePlan) { plan in
            Button("Replace log", role: .destructive) { restore(plan) }
            Button("Cancel", role: .cancel) {}
        } message: { plan in
            Text(restoreMessage(plan))
        }
        .alert("Backup unavailable", isPresented: errorPresented($errorMessage)) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func exportBackup() {
        guard var copy = store.data else { return }
        // Alert preferences belong to the device and are never transferred.
        copy.settings.missedClockOutReminder = false
        do {
            document = try BackupDocument(data: LedgerFile.encode(copy))
            exportOpen = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func readBackup(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let data = try LedgerFile.decodeBackup(Data(contentsOf: url), now: Date())
            restorePlan = RestorePlan(next: data, current: store.data)
        } catch {
            errorMessage = "Choose a valid Shift Tally JSON backup. " + error.localizedDescription
        }
    }

    private func restoreMessage(_ plan: RestorePlan) -> String {
        let count = plan.next.ledger.shifts.count
        let countLabel = count == 1 ? "1 shift" : "\(count) shifts"
        let open = plan.next.ledger.activeShift == nil ? "" : " One shift is still open."
        let undo = plan.current == nil ? "" : " You can undo this until the next saved change."
        return "This backup has " + countLabel + ". It will replace local shifts and pay settings." + open + undo
    }

    private func restore(_ plan: RestorePlan) {
        do { try store.restore(plan.next, replacing: plan.current, now: Date()) }
        catch { errorMessage = error.localizedDescription }
    }

    private struct RestorePlan {
        let next: ShiftTallyData
        let current: ShiftTallyData?
    }
}

private struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct PeriodCSVShare: Transferable {
    let ledger: Ledger
    let period: DateInterval
    let captured: Date
    let rate: HourlyRate?

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { (item: PeriodCSVShare) in
            PeriodCSV.render(ledger: item.ledger, period: item.period, through: item.captured, rate: item.rate)
        }
        .suggestedFileName("Shift-Tally-Pay-Period.csv")
    }
}

func money(_ amount: Decimal, rate: HourlyRate) -> String {
    amount.formatted(.currency(code: rate.currencyCode).precision(.fractionLength(rate.fractionDigits)))
}

private func errorPresented(_ message: Binding<String?>) -> Binding<Bool> {
    Binding(
        get: { message.wrappedValue != nil },
        set: { if !$0 { message.wrappedValue = nil } }
    )
}
