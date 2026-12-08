import Foundation
import SwiftUI
import ShiftTallyCore

@MainActor
struct ShiftTallyView: View {
    @ObservedObject var store: ShiftStore
    @Environment(\.timeZone) private var timeZone
    @State private var tab = Section.today
    @State private var periodAnchor: Date?
    @State private var edit: EditRequest?
    @State private var punchError: String?

    var body: some View {
        Group {
            if let ledger = store.ledger {
                TabView(selection: $tab) {
                    timeline(ledger) { ledger, now in today(ledger, now: now) }
                        .tabItem { Label("Today", systemImage: "clock") }
                        .tag(Section.today)

                    timeline(ledger) { ledger, now in periods(ledger, now: now) }
                        .tabItem { Label("Pay Period", systemImage: "calendar") }
                        .tag(Section.period)

                    ReleaseSettingsView(store: store, workCalendar: workCalendar)
                        .tabItem { Label("Settings", systemImage: "gearshape") }
                        .tag(Section.settings)
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    WorkplaceRemindersView(ledger: ledger)
                        .frame(maxWidth: 500, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.canvas)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Can’t open the log")
                            .font(.title.bold())
                            .accessibilityAddTraits(.isHeader)
                        Text(store.loadError ?? "The on-device log is unavailable.")
                            .foregroundStyle(Palette.muted)
                        Button("Try again", action: store.reload)
                            .buttonStyle(.borderedProminent)
                            .foregroundStyle(Palette.canvas)
                        BackupControls(store: store)
                        WorkplaceRemindersRecoveryView()
                    }
                    .padding(24)
                    .frame(maxWidth: 540, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .background(Palette.canvas.ignoresSafeArea())
            }
        }
        .sheet(item: $edit) { request in
            ShiftEditor(store: store, request: request, workCalendar: workCalendar) { start, end in
                guard tab == .period, let settings = store.data?.settings else { return }
                let now = Date()
                if let selected = workCalendar.payPeriod(containing: periodAnchor ?? now, settings: settings),
                   start < selected.end, (end ?? now) > selected.start { return }
                periodAnchor = start
            }
        }
        .alert("Couldn’t update the log", isPresented: Binding(
            get: { punchError != nil },
            set: { if !$0 { punchError = nil } }
        )) {
            Button("OK", role: .cancel) { punchError = nil }
        } message: {
            Text(punchError ?? "")
        }
    }

    private var workCalendar: WorkCalendar { WorkCalendar(timeZone: timeZone) }

    private func timeline<Content: View>(
        _ ledger: Ledger, @ViewBuilder content: @escaping (Ledger, Date) -> Content
    ) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            ScrollView {
                content(ledger, context.date)
                    .padding(.horizontal, 20)
                    .padding(.top, 22)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 540)
                    .frame(maxWidth: .infinity)
            }
            .background(Palette.canvas.ignoresSafeArea())
        }
        .toolbarBackground(Palette.canvas, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }

    private func today(_ ledger: Ledger, now: Date) -> some View {
        let active = ledger.activeShift
        let summary = workCalendar.interval(for: .day, containing: now).map {
            ledger.summary(in: $0, through: now)
        }
        let netToday = summary?.totals.net ?? 0
        let onBreak = active?.openBreak != nil
        let status: String
        let mainAction: Punch
        if onBreak {
            status = "On unpaid break"
            mainAction = .resume
        } else if active != nil {
            status = "Clocked in"
            mainAction = .startBreak
        } else {
            status = "Clocked out"
            mainAction = .clockIn
        }

        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Today")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(dateLabel(now, zone: timeZone, style: .dateTime.weekday(.wide).month(.wide).day()))
                    .foregroundStyle(Palette.muted)
            }

            VStack(alignment: .leading, spacing: 12) {
                Label(status, systemImage: onBreak ? "pause.circle.fill" : active == nil ? "circle" : "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(onBreak ? Palette.amber : active == nil ? Palette.muted : Palette.mint)
                Text(active == nil ? "Net today" : "Net this shift")
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                DurationReadout(
                    seconds: active?.totals(through: now).net ?? netToday,
                    prominent: true,
                    color: onBreak ? Palette.amber : Palette.text
                )
                if let active {
                    Text("In " + dateLabel(active.start, zone: timeZone))
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                    if let pause = active.openBreak {
                        Text("Break since " + dateLabel(pause.start, zone: timeZone))
                            .font(.subheadline)
                            .foregroundStyle(Palette.amber)
                    }
                }
                punchButton(mainAction, prominent: true)
                    .padding(.top, 4)
                if active != nil { punchButton(.clockOut, prominent: false) }
            }
            .clockPanel()

            if let summary {
                totalsPanel(summary.totals, showNet: active != nil)
                    .clockPanel()
            }

            if let active {
                if store.data?.settings.missedClockOutReminder == true,
                   now.timeIntervalSince(active.start) >= MissedClockOutReminder.delay {
                    Text("This shift has been open for at least 12 hours.")
                        .font(.subheadline)
                        .foregroundStyle(Palette.amber)
                }
                correctionButton("Correct current shift", icon: "pencil") {
                    edit = EditRequest(shift: active, seedEnd: Date())
                }
            } else if let last = summary?.entries.last?.shift {
                correctionButton("Correct last shift", icon: "pencil") {
                    edit = EditRequest(shift: last, seedEnd: Date())
                }
            }
            correctionButton("Add missed shift", icon: "plus.circle") {
                edit = EditRequest(shift: nil, seedEnd: Date())
            }
            undoButton
        }
        .foregroundStyle(Palette.text)
    }

    private func periods(_ ledger: Ledger, now: Date) -> some View {
        let settings = store.data?.settings ?? PaySettings()
        let current = workCalendar.payPeriod(containing: now, settings: settings)
        let selected = workCalendar.payPeriod(containing: periodAnchor ?? now, settings: settings)
        let summary = selected.map { ledger.summary(in: $0, through: now) }

        return VStack(alignment: .leading, spacing: 18) {
            Text("Pay Period")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)

            if let selected, let current, let summary {
                periodTotals(settings: settings, selected: selected, current: current, totals: summary.totals)
                ShareLink(
                    item: PeriodCSVShare(ledger: ledger, period: selected, captured: now, rate: settings.hourlyRate),
                    preview: SharePreview("Shift Tally pay period CSV")
                ) {
                    Label("Share period CSV", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)

                correctionButton("Add missed shift", icon: "plus.circle") {
                    let seed = selected.start == current.start ? Date() : selected.end.addingTimeInterval(-60)
                    edit = EditRequest(shift: nil, seedEnd: seed)
                }
                undoButton

                if summary.entries.isEmpty {
                    Text("No shifts in this pay period.")
                        .foregroundStyle(Palette.muted)
                        .clockPanel()
                } else {
                    Text("Shifts")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    LazyVStack(spacing: 12) {
                        ForEach(summary.entries.reversed(), id: \.shift.id) { entry in
                            shiftRow(entry)
                        }
                    }
                }
            } else {
                Text("No pay period is available for this date.")
                    .foregroundStyle(Palette.muted)
                Button("Go to current period") { periodAnchor = nil }
            }
        }
        .foregroundStyle(Palette.text)
        .onChange(of: settings.cycle) { _, _ in periodAnchor = nil }
        .onChange(of: settings.anchor) { _, _ in periodAnchor = nil }
    }

    private func periodTotals(
        settings: PaySettings, selected: DateInterval, current: DateInterval, totals: WorkTotals
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent { periodControls(selected: selected, current: current) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(settings.cycle.title).font(.subheadline).foregroundStyle(Palette.muted)
                    Text(periodRange(selected)).font(.headline)
                }
            }
            Text("Net worked").font(.subheadline).foregroundStyle(Palette.muted)
            DurationReadout(seconds: totals.net, prominent: true)
            totalsPanel(totals, showNet: false)
            if let rate = settings.hourlyRate {
                Divider()
                if let minor = rate.estimatedMinorUnits(netSeconds: totals.net) {
                    LabeledContent("Estimated gross", value: money(rate.majorUnits(for: minor), rate: rate))
                        .font(.headline)
                } else {
                    Text("Gross estimate is out of range.").foregroundStyle(Palette.amber)
                }
                Text(money(rate.amount, rate: rate) + " per hour for all net time. Before taxes, overtime, and deductions.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
        }
        .clockPanel()
    }

    private func totalsPanel(_ totals: WorkTotals, showNet: Bool) -> some View {
        VStack(spacing: 8) {
            LabeledContent("Elapsed") { DurationReadout(seconds: totals.elapsed) }
            LabeledContent("Unpaid breaks") { DurationReadout(seconds: totals.unpaid, color: Palette.amber) }
            if showNet {
                LabeledContent("Net today") { DurationReadout(seconds: totals.net) }
            }
        }
    }

    private func periodRange(_ selected: DateInterval) -> String {
        let first = dateLabel(selected.start, zone: timeZone, style: .dateTime.month(.abbreviated).day().year())
        let last = dateLabel(
            selected.end.addingTimeInterval(-1), zone: timeZone,
            style: .dateTime.month(.abbreviated).day().year()
        )
        return first + " – " + last
    }

    private func periodControls(selected: DateInterval, current: DateInterval) -> some View {
        HStack(spacing: 2) {
            periodArrow("Previous pay period", icon: "chevron.left") {
                periodAnchor = selected.start.addingTimeInterval(-1)
            }
            periodArrow("Next pay period", icon: "chevron.right") {
                periodAnchor = selected.end >= current.start ? nil : selected.end
            }
            .disabled(selected.start >= current.start)
        }
        .buttonStyle(.bordered)
    }

    private func periodArrow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(minWidth: 24, minHeight: 32)
        }
        .accessibilityLabel(Text(title))
    }

    @ViewBuilder private var undoButton: some View {
        if let title = store.undoTitle {
            correctionButton(title, icon: "arrow.uturn.backward") {
                do { try store.undoLastChange() } catch { punchError = error.localizedDescription }
            }
        }
    }

    private func shiftRow(_ entry: ShiftSlice) -> some View {
        Button {
            edit = EditRequest(shift: entry.shift, seedEnd: Date())
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(dateLabel(entry.shift.start, zone: timeZone))
                        .font(.headline)
                    Spacer()
                    Image(systemName: "pencil")
                        .foregroundStyle(Palette.mint)
                        .accessibilityHidden(true)
                }
                if let end = entry.shift.end {
                    Text("Out " + dateLabel(end, zone: timeZone))
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                } else {
                    Text(entry.shift.openBreak == nil ? "Clocked in" : "On unpaid break")
                        .font(.subheadline)
                        .foregroundStyle(entry.shift.openBreak == nil ? Palette.mint : Palette.amber)
                }
                LabeledContent {
                    DurationReadout(seconds: entry.totals.net)
                } label: {
                    Text("Net in period")
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                }
            }
            .clockPanel()
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens this shift for correction")
    }

    private func correctionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.mint)
    }

    private func punchButton(_ punch: Punch, prominent: Bool) -> some View {
        Button {
            do {
                let now = Date()
                try store.change { ledger in
                    try punch.apply(to: &ledger, at: now)
                }
            } catch {
                punchError = error.localizedDescription
            }
        } label: {
            Label(punch.title, systemImage: punch.icon)
                .font(.title3.weight(.bold))
                .foregroundStyle(prominent ? Palette.canvas : Palette.text)
                .padding(.vertical, 13)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(
                    prominent ? punch.color : Palette.canvas, in: RoundedRectangle(cornerRadius: 13)
                )
                .overlay {
                    if !prominent {
                        RoundedRectangle(cornerRadius: 13).strokeBorder(Palette.line, lineWidth: 1)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private enum Section: Hashable { case today, period, settings }

    private enum Punch: Equatable {
        case clockIn, startBreak, resume, clockOut

        var title: String {
            switch self {
            case .clockIn: "Clock In"
            case .startBreak: "Break"
            case .resume: "Resume"
            case .clockOut: "Clock Out"
            }
        }

        var icon: String {
            switch self {
            case .clockIn: "play.fill"
            case .startBreak: "pause.fill"
            case .resume: "play.fill"
            case .clockOut: "stop.fill"
            }
        }

        var color: Color { self == .startBreak || self == .resume ? Palette.amber : Palette.mint }

        func apply(to ledger: inout Ledger, at now: Date) throws {
            switch self {
            case .clockIn: try ledger.clockIn(at: now)
            case .startBreak: try ledger.startBreak(at: now)
            case .resume: try ledger.resume(at: now)
            case .clockOut: try ledger.clockOut(at: now)
            }
        }
    }
}
