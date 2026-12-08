import Foundation
import SwiftUI
import UIKit
import ShiftTallyCore

@main
@MainActor
struct ShiftTallyApp: App {
    @UIApplicationDelegateAdaptor(ShiftTallyAppDelegate.self) private var appDelegate
    @StateObject private var store = ShiftStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ShiftTallyView(store: store)
                .tint(Palette.mint)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    WorkplaceRemindersLifecycle.sceneDidChange(phase)
                    if phase == .active { store.refreshMissedClockOutReminder() }
                }
                .onChange(of: store.ledger, initial: true) { _, ledger in
                    WorkplaceRemindersLifecycle.ledgerDidChange(ledger)
                }
        }
    }
}

@MainActor
final class ShiftTallyAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        WorkplaceRemindersLifecycle.start {
            guard let file = ShiftStore.localFile else { throw ShiftStore.StorageError.unavailable }
            return try file.load()
        }
        return true
    }
}

@MainActor
final class ShiftStore: ObservableObject {
    @Published private(set) var data: ShiftTallyData?
    @Published private(set) var loadError: String?
    @Published private(set) var reminderError: String?
    @Published private var undo: Undo?
    private let reminder = MissedClockOutReminder()
    private let file = ShiftStore.localFile

    static var localFile: LedgerFile? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first.map { folder in
                LedgerFile(url: folder
                    .appendingPathComponent("ShiftTally", isDirectory: true)
                    .appendingPathComponent("ledger.json"))
            }
    }

    var ledger: Ledger? { data?.ledger }
    var undoTitle: String? { undo?.title }

    init() {
        reload()
    }

    func reload() {
        do {
            guard let file else { throw StorageError.unavailable }
            data = try file.loadData()
            loadError = nil
        } catch {
            data = nil
            loadError = error.localizedDescription
        }
        undo = nil
        refreshMissedClockOutReminder()
    }

    func change(undoTitle: String? = nil, _ update: (inout Ledger) throws -> Void) throws {
        guard var candidate = data else { throw StorageError.unavailable }
        try update(&candidate.ledger)
        try commit(candidate, undoTitle: undoTitle)
    }

    func updateSettings(_ settings: PaySettings, expected: PaySettings) throws {
        guard var candidate = data else { throw StorageError.unavailable }
        guard candidate.settings == expected else { throw StorageError.changed }
        candidate.settings = settings
        try commit(candidate)
    }

    func restore(_ backup: ShiftTallyData, replacing expected: ShiftTallyData?, now: Date) throws {
        guard data == expected else { throw StorageError.changed }
        try backup.ledger.validateForRestore(at: now)
        var candidate = backup
        candidate.settings.missedClockOutReminder = data?.settings.missedClockOutReminder ?? false
        try commit(candidate, undoTitle: "Undo restore")
    }

    func undoLastChange() throws {
        guard let undo, data == undo.after else { throw StorageError.changed }
        try commit(undo.before)
    }

    func refreshMissedClockOutReminder() {
        let shift = data?.settings.missedClockOutReminder == true ? data?.ledger.activeShift : nil
        reminder.sync(shift: shift) { [weak self] error in self?.reminderError = error }
    }

    private func commit(_ candidate: ShiftTallyData, undoTitle: String? = nil) throws {
        guard let file else { throw StorageError.unavailable }
        guard candidate != data else { return }
        do {
            try file.saveData(candidate)
        } catch {
            throw StorageError.saveFailed
        }
        if let previous = data, let undoTitle {
            undo = Undo(before: previous, after: candidate, title: undoTitle)
        } else {
            undo = nil
        }
        data = candidate
        loadError = nil
        refreshMissedClockOutReminder()
    }

    private struct Undo {
        let before: ShiftTallyData
        let after: ShiftTallyData
        let title: String
    }

    enum StorageError: LocalizedError {
        case unavailable, saveFailed, changed

        var errorDescription: String? {
            switch self {
            case .unavailable:
                "The on-device log is unavailable."
            case .saveFailed:
                "The log couldn’t be saved to this device. Your last saved shifts are intact. Check available storage and try again."
            case .changed:
                "The log changed while this screen was open. Reopen it and try again."
            }
        }
    }
}

enum Palette {
    static let canvas = Color(red: 0.030, green: 0.059, blue: 0.119)
    static let face = Color(red: 0.063, green: 0.111, blue: 0.196)
    static let line = Color(red: 0.20, green: 0.27, blue: 0.38)
    static let text = Color(red: 0.96, green: 0.97, blue: 1.0)
    static let muted = Color(red: 0.69, green: 0.75, blue: 0.84)
    static let mint = Color(red: 0.51, green: 0.96, blue: 0.79)
    static let amber = Color(red: 1.0, green: 0.78, blue: 0.39)
}

struct DurationReadout: View {
    let seconds: TimeInterval
    var prominent = false
    var color = Palette.text
    @ScaledMetric(relativeTo: .largeTitle) private var faceSize = 58

    var body: some View {
        let whole = Int64(exactly: max(0, seconds).rounded(.down)) ?? 0
        let hours = whole / 3600
        let minutes = whole / 60 % 60
        let remainder = whole % 60
        Text(String(format: "%02lld:%02lld:%02lld", hours, minutes, remainder))
            .font(prominent ? .system(size: faceSize, weight: .semibold, design: .monospaced)
                            : .system(.headline, design: .monospaced).weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.45)
            .accessibilityLabel(Text("\(hours) hours, \(minutes) minutes, \(remainder) seconds"))
    }
}

func dateLabel(
    _ date: Date, zone: TimeZone, style: Date.FormatStyle = .dateTime.month(.abbreviated).day().year().hour().minute()
) -> String {
    var format = style
    format.timeZone = zone
    return date.formatted(format)
}

func utcOffset(_ date: Date, zone: TimeZone) -> String {
    let seconds = zone.secondsFromGMT(for: date)
    let minutes = abs(seconds) / 60
    return "UTC" + (seconds < 0 ? "−" : "+")
        + String(format: "%02d:%02d", Int32(minutes / 60), Int32(minutes % 60))
}

extension View {
    func clockPanel() -> some View {
        self.padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.face, in: RoundedRectangle(cornerRadius: 22))
            .overlay {
                RoundedRectangle(cornerRadius: 22).strokeBorder(Palette.line, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}
