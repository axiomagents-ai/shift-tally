import CoreLocation
import Foundation
import Security
import ShiftTallyCore
import SwiftUI
import UIKit
import UserNotifications

private typealias Reminder = WorkplaceReminderPolicy

/// Call from the app delegate at launch, and forward root scene and ledger changes.
@MainActor
public enum WorkplaceRemindersLifecycle {
    public static func start(
        otherNotificationCategories: Set<UNNotificationCategory> = [],
        loadLedger: @escaping () throws -> Ledger
    ) {
        WorkplaceReminderController.shared.start(otherNotificationCategories: otherNotificationCategories, loadLedger: loadLedger)
    }

    public static func sceneDidChange(_ phase: ScenePhase) {
        WorkplaceReminderController.shared.sceneDidChange(phase)
    }

    public static func ledgerDidChange(_ ledger: Ledger?) {
        if ledger?.activeShift != nil || ledger == nil {
            WorkplaceReminderController.shared.discardArrivals()
        }
    }
}

/// Mount in the Today screen, alongside the existing clock controls.
@MainActor
public struct WorkplaceRemindersView: View {
    public let ledger: Ledger

    @ObservedObject private var controller = WorkplaceReminderController.shared
    @State private var settingsOpen = false

    public init(ledger: Ledger) {
        self.ledger = ledger
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let candidate = controller.visibleCandidate, controller.allowsForegroundPresentation(of: candidate),
               candidate.isReviewable(at: Date()), ledger.activeShift == nil {
                Text("Working today? Use Clock In when you start.")
                    .font(.subheadline)
                Button("Cancel / Not working", role: .cancel) {
                    controller.withdraw(id: candidate.id)
                }
                .buttonStyle(.bordered)
            }

            Button {
                settingsOpen = true
            } label: {
                Label("Workplace reminders", systemImage: "bell")
            }
            .buttonStyle(.bordered)
            .sheet(isPresented: $settingsOpen) {
                WorkplaceReminderSettings(controller: controller)
            }
        }
    }
}

/// Mount on the ledger error screen so workplace data can still be deleted.
@MainActor
public struct WorkplaceRemindersRecoveryView: View {
    @ObservedObject private var controller = WorkplaceReminderController.shared
    @State private var cleanupRequested = false

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Turn off and delete workplace", role: .destructive) {
                cleanupRequested = true
                controller.disable()
            }
            if (cleanupRequested || controller.needsStorageCleanup), let status = controller.status {
                Text(status).font(.subheadline)
            }
        }
    }
}

@MainActor
private struct WorkplaceReminderSettings: View {
    @ObservedObject var controller: WorkplaceReminderController
    @Environment(\.dismiss) private var dismiss
    @State private var schedule = Reminder.Schedule(
        arrivalMinutes: [.monday: 540, .tuesday: 540, .wednesday: 540, .thursday: 540, .friday: 540],
        minutesEarly: 30, minutesLate: 45
    )
    @State private var editingBoundary = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Get an optional reminder near one workplace during your chosen arrival window. Clock in yourself when you start.")
                    Text("Set up while at work. The app saves one 200 m boundary on this iPhone and uses iOS boundary events. You can turn reminders off any time.")
                }
                Section {
                    ForEach(Reminder.Weekday.mondayFirst, id: \.self) { day in
                        let name = Calendar(identifier: .gregorian).weekdaySymbols[day.rawValue - 1]
                        Toggle(name, isOn: Binding(
                            get: { schedule.arrivalMinutes[day] != nil },
                            set: { schedule.arrivalMinutes[day] = $0 ? 540 : nil }
                        ))
                        if schedule.arrivalMinutes[day] != nil {
                            DatePicker("\(name) arrival", selection: timeBinding(for: day), displayedComponents: .hourAndMinute)
                                .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
                        }
                    }
                    Stepper("\(schedule.minutesEarly) minutes early", value: $schedule.minutesEarly, in: 0...120, step: 5)
                    Stepper("\(schedule.minutesLate) minutes late", value: $schedule.minutesLate, in: 5...120, step: 5)
                } header: {
                    Text("Weekly arrival window")
                } footer: {
                    let zone = editingBoundary ? TimeZone.current : controller.settings?.zone ?? .current
                    Text("Uses workplace time (\(zone.identifier)).")
                }
                .disabled(controller.isCapturing)

                Section("Workplace") {
                    if controller.settings == nil || editingBoundary {
                        Button("Save current location as workplace") {
                            controller.captureBoundary(schedule: schedule)
                        }
                        .disabled(!schedule.isValid || controller.isCapturing)
                        if controller.isCapturing { ProgressView("Getting current location…") }
                    } else {
                        Button("Save arrival schedule") { controller.saveSchedule(schedule) }
                            .disabled(!schedule.isValid || schedule == controller.settings?.schedule)
                        Button("Replace workplace") { editingBoundary = true }
                    }
                    if controller.settings != nil || controller.needsStorageCleanup {
                        Button("Turn off and delete workplace", role: .destructive) {
                            controller.disable()
                        }
                    }
                }

                if let workplace = controller.settings {
                    Section("Delivery") {
                        Text(controller.deliveryLabel)
                        Toggle("Background reminders", isOn: Binding(
                            get: { controller.settings?.backgroundEnabled ?? false },
                            set: { controller.setBackgroundEnabled($0) }
                        ))
                        if workplace.backgroundEnabled {
                            Text("With Always access, iOS checks your saved boundary even when Shift Tally is closed. Alerts are limited to your scheduled arrival window. Turn off Background reminders here to keep reminders in the app, or delete your workplace above.")
                            if controller.checkingNotificationPermission {
                                ProgressView("Checking notifications…")
                            } else if !controller.notificationsAllowed {
                                Button("Allow Shift Tally notifications") { controller.allowNotifications() }
                            } else if controller.authorization == .authorizedWhenInUse {
                                Button("Allow background location") { controller.allowBackgroundLocation() }
                            }
                        }
                    }
                }
                if let status = controller.status {
                    Section { Text(status) }
                }
            }
            .navigationTitle("Workplace reminders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                if let saved = controller.settings { schedule = saved.schedule }
            }
            .onChange(of: controller.settings?.id) { _, _ in editingBoundary = false }
            .onDisappear { controller.cancelCapture() }
        }
    }

    private func timeBinding(for day: Reminder.Weekday) -> Binding<Date> {
        Binding(
            get: { Date(timeIntervalSince1970: Double(schedule.arrivalMinutes[day] ?? 540) * 60) },
            set: { date in
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(secondsFromGMT: 0)!
                let time = calendar.dateComponents([.hour, .minute], from: date)
                schedule.arrivalMinutes[day] = (time.hour ?? 0) * 60 + (time.minute ?? 0)
            }
        )
    }
}

private let regionPrefix = "shift-tally.workplace.region."
private let reminderCategory = "shift-tally.workplace.arrival"
private let cancelReminderAction = "shift-tally.workplace.not-working"
private let notificationPrefix = "shift-tally.workplace.notification."

private struct WorkplaceSettings: Codable {
    static let radius: CLLocationDistance = 200
    let id: UUID
    let latitude: Double
    let longitude: Double
    let timeZoneID: String
    var schedule: Reminder.Schedule
    var backgroundEnabled = false

    var zone: TimeZone { TimeZone(identifier: timeZoneID) ?? TimeZone(secondsFromGMT: 0)! }
    var center: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    var regionID: String { regionPrefix + id.uuidString }

    var region: CLCircularRegion {
        let region = CLCircularRegion(center: center, radius: Self.radius, identifier: regionID)
        region.notifyOnEntry = true
        region.notifyOnExit = true
        return region
    }
}

private struct WorkplaceRecord: Codable {
    var settings: WorkplaceSettings
    var reminders = Reminder.State()
    var backgroundCandidate: Bool?
}

private struct WorkplaceFile {
    let url: URL
    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    static func local() -> Self? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first.map {
            Self(url: $0.appendingPathComponent("ShiftTallyWorkplace", isDirectory: true)
                .appendingPathComponent("reminders-v1.json"))
        }
    }

    func load() throws -> WorkplaceRecord? {
        do {
            let record = try JSONDecoder().decode(WorkplaceRecord.self, from: Data(contentsOf: url))
            guard CLLocationCoordinate2DIsValid(record.settings.center), record.settings.schedule.isValid,
                  TimeZone(identifier: record.settings.timeZoneID) != nil else { throw CocoaError(.fileReadCorruptFile) }
            return record
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func save(_ record: WorkplaceRecord) throws {
        var directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try JSONEncoder().encode(record).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func delete() throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            // Already absent.
        }
    }
}

/// Keep the grant separate from the file it authorizes so revocation can survive a failed file deletion.
private struct WorkplaceConsentStore {
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "shift-tally") + ".workplace-reminders",
            kSecAttrAccount as String: "consent",
            kSecAttrSynchronizable as String: false
        ]
    }

    func load() throws -> Reminder.Consent? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw StorageFailure.unavailable }
        return Reminder.Consent(storedValue: data)
    }

    func save(_ consent: Reminder.Consent) throws {
        let attributes: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: consent.storedValue
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound,
              SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) == errSecSuccess else {
            throw StorageFailure.unavailable
        }
    }

    func revoke() throws {
        do {
            try save(.off)
        } catch {
            // An absent grant also refuses activation. Use deletion if the off write failed.
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw error }
        }
    }

    private enum StorageFailure: Error { case unavailable }
}

@MainActor
private final class WorkplaceReminderController: NSObject, ObservableObject, CLLocationManagerDelegate, UNUserNotificationCenterDelegate {
    private enum AlertAccess: Equatable { case pending, allowed, denied }

    private struct ArrivalSignal {
        let regionID: String
        let receivedAt: Date
    }

    private struct DefaultTap {
        let candidateID: UUID
        let receivedAt: Date
    }

    static let shared = WorkplaceReminderController()

    @Published private(set) var settings: WorkplaceSettings?
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private var alertAccess = AlertAccess.pending
    @Published private(set) var visibleCandidate: Reminder.Candidate?
    @Published private(set) var isCapturing = false
    @Published private(set) var needsStorageCleanup = false
    @Published private(set) var status: String?

    private let manager = CLLocationManager()
    private let center = UNUserNotificationCenter.current()
    private let file = WorkplaceFile.local()
    private let consentStore = WorkplaceConsentStore()
    private var loadLedger: (() throws -> Ledger)?
    private var record: WorkplaceRecord?
    private var consent: Reminder.Consent?
    private var isForeground = false
    private var captureManager: CLLocationManager?
    private var captureSchedule: Reminder.Schedule?
    private var captureTimeout: Task<Void, Never>?
    private var candidateTimer: Task<Void, Never>?
    private var registerCategories: Task<Void, Never>?
    private var checkingRegion: (candidateID: UUID, permissionCheck: Int?)?
    private var registeringRegion: String?
    private var stoppedRegion: String?
    private var retryRevocation = false
    private var notificationCheck = 0
    private var deferredArrival: ArrivalSignal?
    private var deferredDefaultTap: DefaultTap?

    var notificationsAllowed: Bool { alertAccess == .allowed }
    var checkingNotificationPermission: Bool { alertAccess == .pending }

    private var hasConsent: Bool {
        guard let settings else { return false }
        return consent?.permits(settings.id) == true
    }

    private var wantsBackgroundMonitoring: Bool {
        hasConsent && settings?.backgroundEnabled == true
            && manager.authorizationStatus == .authorizedAlways
            && manager.accuracyAuthorization == .fullAccuracy
    }

    private var canDeliverInBackground: Bool { wantsBackgroundMonitoring && notificationsAllowed }
    private var backgroundCheckPending: Bool { wantsBackgroundMonitoring && checkingNotificationPermission }

    private var backgroundCandidate: Reminder.Candidate? {
        guard record?.backgroundCandidate == true else { return nil }
        return record?.reminders.candidate
    }

    private var canReceiveBoundary: Bool {
        let access = manager.authorizationStatus
        return hasConsent && manager.accuracyAuthorization == .fullAccuracy &&
            (canDeliverInBackground || (isForeground && (access == .authorizedWhenInUse || access == .authorizedAlways)))
    }

    var deliveryLabel: String {
        if canDeliverInBackground && notificationsAllowed {
            return "iOS may also show reminders in the background."
        }
        return "Reminders appear in the app when iOS delivers a boundary event."
    }

    func start(otherNotificationCategories: Set<UNNotificationCategory>, loadLedger: @escaping () throws -> Ledger) {
        guard self.loadLedger == nil else { return }
        self.loadLedger = loadLedger
        center.delegate = self
        let cancel = UNNotificationAction(identifier: cancelReminderAction, title: "Cancel / Not working", options: [])
        let category = UNNotificationCategory(identifier: reminderCategory, actions: [cancel],
                                              intentIdentifiers: [], options: [.customDismissAction])
        registerCategories = Task {
            let otherIDs = Set(otherNotificationCategories.map(\.identifier))
            let existing = await center.notificationCategories()
            var categories = Set(existing.filter { !otherIDs.contains($0.identifier) && $0.identifier != reminderCategory })
            categories.formUnion(otherNotificationCategories.filter { $0.identifier != reminderCategory })
            categories.insert(category)
            center.setNotificationCategories(categories)
        }
        loadRecord()
        manager.delegate = self
        reconcile()
        sweepNotifications()
        refreshNotificationPermission()
    }

    func sceneDidChange(_ phase: ScenePhase) {
        guard loadLedger != nil else { return }
        switch phase {
        case .active:
            isForeground = true
            if needsStorageCleanup {
                if retryRevocation { disable() } else { loadRecord() }
            }
            refreshNotificationPermission()
            sweepNotifications()
        case .background:
            isForeground = false
            visibleCandidate = nil
            cancelCapture()
            refreshNotificationPermission()
        default:
            break
        }
    }

    func captureBoundary(schedule: Reminder.Schedule) {
        guard loadLedger != nil, isForeground, schedule.isValid, captureManager == nil else { return }
        guard file != nil, !needsStorageCleanup,
              CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else {
            status = "Workplace reminders are unavailable. You can still clock in from Today."
            return
        }

        status = nil
        let capture = CLLocationManager()
        capture.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        captureSchedule = schedule
        captureManager = capture
        isCapturing = true
        capture.delegate = self
        if capture.authorizationStatus == .notDetermined {
            capture.requestWhenInUseAuthorization()
        } else {
            continueCapture(capture)
        }
    }

    func cancelCapture() {
        captureTimeout?.cancel()
        captureTimeout = nil
        captureManager?.delegate = nil
        captureManager?.stopUpdatingLocation()
        captureManager = nil
        captureSchedule = nil
        isCapturing = false
    }

    func saveSchedule(_ schedule: Reminder.Schedule) {
        guard schedule.isValid, var record, record.settings.schedule != schedule else { return }
        let old = record.reminders.withdraw()
        record.backgroundCandidate = nil
        record.settings.schedule = schedule
        if save(record) {
            deferredArrival = nil
            deferredDefaultTap = nil
            clearPresentation(of: old)
            status = "Arrival schedule saved."
        }
    }

    func disable() {
        consent = .off
        suspendWorkplace()
        let didRevokeConsent = (try? consentStore.revoke()) != nil
        let didDeleteBoundary = file.map { (try? $0.delete()) != nil } ?? false
        needsStorageCleanup = !didRevokeConsent || !didDeleteBoundary
        retryRevocation = needsStorageCleanup
        switch (didRevokeConsent, didDeleteBoundary) {
        case (true, true):
            status = "Workplace reminders are off and the saved workplace was deleted."
        case (true, false):
            status = "Workplace reminders are off. The saved workplace couldn’t be deleted. Try again."
        case (false, true):
            status = "The saved workplace was deleted. Try again to finish clearing its consent."
        case (false, false):
            status = "Couldn’t finish turning off reminders. Disable Shift Tally location access in iPhone Settings and retry deletion."
        }
    }

    private func suspendWorkplace() {
        cancelCapture()
        if let settings { manager.stopMonitoring(for: settings.region) }
        for region in manager.monitoredRegions where region.identifier.hasPrefix(regionPrefix) {
            manager.stopMonitoring(for: region)
        }
        registeringRegion = nil
        stoppedRegion = nil
        deferredArrival = nil
        deferredDefaultTap = nil
        clearPresentation(of: record?.reminders.candidate)
        record = nil
        settings = nil
        sweepNotifications()
    }

    func allowBackgroundLocation() {
        guard isForeground, hasConsent, settings?.backgroundEnabled == true, notificationsAllowed,
              authorization == .authorizedWhenInUse else { return }
        manager.requestAlwaysAuthorization()
        status = "Choose Always in iPhone Settings if background location is unavailable here."
    }

    func allowNotifications() {
        guard isForeground, hasConsent, let settings, settings.backgroundEnabled else { return }
        let workplaceID = settings.id
        Task {
            let permissions = await center.notificationSettings()
            guard isForeground, hasConsent, self.settings?.id == workplaceID,
                  self.settings?.backgroundEnabled == true else { return }
            if permissions.authorizationStatus == .notDetermined {
                // The app's first grant must also cover the independent clock-out alert sound.
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            refreshNotificationPermission(reportDenial: true)
        }
    }

    func setBackgroundEnabled(_ enabled: Bool) {
        guard isForeground, var record, record.settings.backgroundEnabled != enabled else { return }
        record.settings.backgroundEnabled = enabled
        let retired = enabled ? nil : record.reminders.withdraw()
        if !enabled { record.backgroundCandidate = nil }
        if save(record) {
            if !enabled {
                deferredArrival = nil
                deferredDefaultTap = nil
            }
            if let retired { clearPresentation(of: retired) }
            reconcile()
            sweepNotifications()
            if enabled { refreshNotificationPermission() }
        }
    }

    func withdraw(id: UUID? = nil) {
        guard var record, let candidate = record.reminders.withdraw(id: id) else { return }
        if deferredDefaultTap?.candidateID == candidate.id { deferredDefaultTap = nil }
        record.backgroundCandidate = nil
        clearPresentation(of: candidate)
        // Fail closed in this process even if the on-disk cancellation cannot be saved.
        if !save(record) {
            disable()
        }
    }

    func discardArrivals() {
        deferredArrival = nil
        deferredDefaultTap = nil
        withdraw()
    }

    private func loadRecord() {
        do {
            let storedConsent = try consentStore.load()
            consent = storedConsent
            guard let storedConsent, case .granted = storedConsent else {
                suspendWorkplace()
                needsStorageCleanup = file?.exists == true
                if needsStorageCleanup {
                    if consent == .off {
                        disable()
                    } else {
                        status = "This saved workplace needs fresh consent. Delete it before setting up reminders again."
                    }
                }
                return
            }
            guard var saved = try file?.load() else {
                suspendWorkplace()
                needsStorageCleanup = false
                return
            }
            guard storedConsent.permits(saved.settings.id) else {
                suspendWorkplace()
                needsStorageCleanup = true
                status = "This saved workplace needs fresh consent. Delete it before setting up reminders again."
                return
            }
            if saved.backgroundCandidate == nil, let legacy = saved.reminders.withdraw() {
                removeNotification(notificationPrefix + legacy.id.uuidString)
                // Ignore the older candidate even if rewriting the file fails. The grant still applies.
                try? write(saved)
            }
            publish(saved)
            needsStorageCleanup = false
            status = nil
        } catch {
            consent = nil
            suspendWorkplace()
            needsStorageCleanup = true
            status = "Workplace settings are unavailable. Unlock this iPhone and reopen the app, or delete the workplace."
        }
    }

    @discardableResult
    private func save(_ record: WorkplaceRecord) -> Bool {
        guard consent?.permits(record.settings.id) == true else { return false }
        do {
            try write(record)
            publish(record)
            return true
        } catch {
            status = "The workplace changes couldn’t be saved."
            return false
        }
    }

    private func write(_ record: WorkplaceRecord) throws {
        guard let file else { throw CocoaError(.fileWriteUnknown) }
        try file.save(record)
    }

    private func publish(_ record: WorkplaceRecord) {
        self.record = record
        settings = record.settings
    }

    private func continueCapture(_ capture: CLLocationManager) {
        guard isForeground, capture === captureManager, captureTimeout == nil else { return }
        switch capture.authorizationStatus {
        case .notDetermined: return
        case .authorizedWhenInUse, .authorizedAlways:
            guard capture.accuracyAuthorization == .fullAccuracy else {
                cancelCapture()
                status = "Turn on Precise Location in iPhone Settings to save a workplace."
                return
            }
            guard manager.maximumRegionMonitoringDistance >= WorkplaceSettings.radius else {
                cancelCapture()
                status = "This iPhone can’t monitor the workplace boundary. Use Today to clock in."
                return
            }
        default:
            cancelCapture()
            status = "Allow location in iPhone Settings to save a workplace."
            return
        }
        captureTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled else { return }
            self?.cancelCapture()
            self?.status = "Couldn’t get a fresh location. Try again at work."
        }
        capture.requestLocation()
    }

    private func finishCapture(locations: [CLLocation]) {
        guard isForeground, let schedule = captureSchedule,
              captureManager?.accuracyAuthorization == .fullAccuracy else {
            cancelCapture()
            return
        }
        cancelCapture()
        let now = Date()
        guard let fix = locations.last(where: {
            CLLocationCoordinate2DIsValid($0.coordinate) && (0...75).contains($0.horizontalAccuracy)
                && (0...20).contains(now.timeIntervalSince($0.timestamp))
        }) else {
            status = "Couldn’t get a fresh, precise location. Try again at work."
            return
        }
        let next = WorkplaceSettings(id: UUID(), latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                                     timeZoneID: TimeZone.current.identifier, schedule: schedule)
        let previous = record?.reminders.candidate
        let nextRecord = WorkplaceRecord(settings: next)
        do {
            try write(nextRecord)
        } catch {
            status = "The workplace couldn’t be saved."
            return
        }
        let grant = Reminder.Consent.granted(next.id)
        do {
            try consentStore.save(grant)
        } catch {
            disable()
            if !needsStorageCleanup { status = "Workplace consent couldn’t be saved. Set up the workplace again." }
            return
        }
        consent = grant
        deferredArrival = nil
        deferredDefaultTap = nil
        publish(nextRecord)
        clearPresentation(of: previous)
        status = "Workplace saved."
        reconcile()
    }

    private func reconcile() {
        let previous = authorization
        authorization = manager.authorizationStatus
        let hasAccess = authorization == .authorizedAlways || authorization == .authorizedWhenInUse
        if settings != nil, !hasAccess || manager.accuracyAuthorization != .fullAccuracy {
            disable()
            if !needsStorageCleanup { status = "Location access changed. Set up a new workplace to use reminders again." }
            return
        }

        let preserveRegistration = isForeground || canDeliverInBackground || backgroundCheckPending
        let desired = hasConsent && hasAccess && preserveRegistration ? settings?.regionID : nil
        let registered = manager.monitoredRegions
        for region in registered where region.identifier.hasPrefix(regionPrefix) && region.identifier != desired {
            stopRegion(region)
        }
        if registeringRegion != desired {
            if let settings, settings.regionID == registeringRegion {
                stopRegion(settings.region)
            }
            registeringRegion = nil
        }
        guard let settings, desired != nil, !needsStorageCleanup,
              CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self),
              manager.maximumRegionMonitoringDistance >= WorkplaceSettings.radius else {
            deferredArrival = nil
            if record?.reminders.candidate != nil { withdraw() }
            return
        }
        if previous == .authorizedAlways && authorization == .authorizedWhenInUse {
            withdraw()
            sweepNotifications()
        }
        if !isForeground, record?.backgroundCandidate != true { withdraw() }
        if (isForeground || canDeliverInBackground), registeringRegion == nil,
           stoppedRegion == settings.regionID || !registered.contains(where: { $0.identifier == settings.regionID }) {
            stoppedRegion = nil
            registeringRegion = settings.regionID
            manager.startMonitoring(for: settings.region)
        }
        prune()
        armCandidateTimer()
    }

    private func stopRegion(_ region: CLRegion) {
        if region.identifier == settings?.regionID { stoppedRegion = region.identifier }
        manager.stopMonitoring(for: region)
    }

    private func acceptArrival(_ signal: ArrivalSignal) {
        let now = Date()
        guard let settings, hasConsent, signal.regionID == settings.regionID, !needsStorageCleanup,
              Reminder.isFreshDeferredEvent(receivedAt: signal.receivedAt, now: now),
              canReceiveBoundary || (!isForeground && backgroundCheckPending),
              let ledger = try? loadLedger?(), ledger.activeShift == nil else { return }
        if !isForeground, backgroundCheckPending {
            if deferredArrival == nil,
               settings.schedule.window(containing: signal.receivedAt,
                   through: signal.receivedAt.addingTimeInterval(Reminder.dwell), in: settings.zone) != nil {
                deferredArrival = signal
            }
            return
        }
        prune(at: signal.receivedAt)
        guard var record, let candidate = record.reminders.offer(
            at: signal.receivedAt, id: UUID(), schedule: settings.schedule, zone: settings.zone, hasActiveShift: false
        ) else { return }
        record.backgroundCandidate = canDeliverInBackground
        guard save(record) else { return }

        armCandidateTimer()
        if canDeliverInBackground {
            Task { await enqueueNotification(for: candidate) }
        }
    }

    private func armCandidateTimer() {
        candidateTimer?.cancel()
        guard let candidate = record?.reminders.candidate else { return }
        let canRequestState = allowsForegroundPresentation(of: candidate)
        candidateTimer = Task { [weak self] in
            if canRequestState {
                try? await Task.sleep(for: .seconds(max(0, candidate.deliverAt.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                self?.checkForegroundCandidate(candidate.id)
            }
            try? await Task.sleep(for: .seconds(max(0, candidate.expiresAt.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.prune()
        }
    }

    private func checkForegroundCandidate(_ id: UUID) {
        guard let candidate = record?.reminders.candidate, candidate.id == id,
              allowsForegroundPresentation(of: candidate) else { return }
        guard let settings, canReview(candidate) else {
            withdraw(id: id)
            return
        }
        guard checkingRegion?.candidateID != id else { return }
        checkingRegion = (id, record?.backgroundCandidate == true ? notificationCheck : nil)
        manager.requestState(for: settings.region)
    }

    func allowsForegroundPresentation(of candidate: Reminder.Candidate) -> Bool {
        isForeground && record?.reminders.candidate?.id == candidate.id
            && Reminder.permitsForegroundPresentation(
                backgroundCandidate: record?.backgroundCandidate,
                backgroundAlertsAllowed: canDeliverInBackground
            )
    }

    private func canReview(_ candidate: Reminder.Candidate) -> Bool {
        guard candidate.isReviewable(at: Date()), canReceiveBoundary,
              let ledger = try? loadLedger?() else { return false }
        return ledger.activeShift == nil
    }

    private func prune(at now: Date = Date()) {
        if let candidate = record?.reminders.candidate, now >= candidate.expiresAt {
            withdraw(id: candidate.id)
        }
        guard var record, let end = record.reminders.suppressUntil, now >= end else { return }
        record.reminders.prune(at: now)
        save(record)
    }

    private func clearPresentation(of candidate: Reminder.Candidate?) {
        candidateTimer?.cancel()
        candidateTimer = nil
        checkingRegion = nil
        visibleCandidate = nil
        if let candidate { removeNotification(notificationPrefix + candidate.id.uuidString) }
    }

    private func refreshNotificationPermission(reportDenial: Bool = false) {
        notificationCheck &+= 1
        let check = notificationCheck
        alertAccess = .pending
        if let backgroundCandidate, visibleCandidate?.id == backgroundCandidate.id { visibleCandidate = nil }
        reconcile()
        Task {
            let permissions = await center.notificationSettings()
            let allowed = permissions.authorizationStatus == .authorized && permissions.alertSetting == .enabled
            resolveNotificationPermission(allowed, check: check, reportDenial: reportDenial)
        }
        Task {
            try? await Task.sleep(for: .seconds(5))
            resolveNotificationPermission(false, check: check, reportDenial: reportDenial)
        }
    }

    private func resolveNotificationPermission(_ allowed: Bool, check: Int, reportDenial: Bool) {
        guard check == notificationCheck, checkingNotificationPermission else { return }
        alertAccess = allowed ? .allowed : .denied
        let deferred = deferredArrival
        deferredArrival = nil
        if canDeliverInBackground {
            revalidateBackgroundCandidate()
            if let deferred { acceptArrival(deferred) }
        } else if let candidate = backgroundCandidate {
            withdraw(id: candidate.id)
        }
        reconcile()
        sweepNotifications()
        recheckDefaultTap()
        if reportDenial, settings?.backgroundEnabled == true, !allowed {
            status = "Allow alerts in iPhone Settings to receive background reminders."
        }
    }

    private func revalidateBackgroundCandidate() {
        guard let candidate = backgroundCandidate else { return }
        let now = Date()
        guard let settings, hasConsent, candidate.isCurrent(at: now, schedule: settings.schedule, zone: settings.zone),
              let ledger = try? loadLedger?(), ledger.activeShift == nil else {
            withdraw(id: candidate.id)
            return
        }
        if now < candidate.deliverAt { Task { await enqueueNotification(for: candidate) } }
    }

    private func enqueueNotification(for candidate: Reminder.Candidate) async {
        await registerCategories?.value
        let permissions = await center.notificationSettings()
        guard permissions.authorizationStatus == .authorized, permissions.alertSetting == .enabled,
              canDeliverInBackground, manager.accuracyAuthorization == .fullAccuracy,
              record?.reminders.candidate?.id == candidate.id else { return }
        let delay = candidate.deliverAt.timeIntervalSinceNow
        guard delay > 0 else { return }

        let content = UNMutableNotificationContent()
        content.title = "Shift Tally"
        content.body = "Review your shift."
        content.categoryIdentifier = reminderCategory
        let identifier = notificationPrefix + candidate.id.uuidString
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        } catch {
            status = "Background alert unavailable. Check Today to clock in."
        }
        if backgroundCandidate?.id != candidate.id || (!canDeliverInBackground && !backgroundCheckPending) {
            removeNotification(identifier)
        }
    }

    private func sweepNotifications() {
        Task {
            let pending = await center.pendingNotificationRequests()
            let delivered = await center.deliveredNotifications()
            let ids = pending.map(\.identifier) + delivered.map(\.request.identifier)
            let keep = canDeliverInBackground || backgroundCheckPending
                ? backgroundCandidate.map { notificationPrefix + $0.id.uuidString } : nil
            for id in Set(ids) where id.hasPrefix(notificationPrefix) && id != keep {
                removeNotification(id)
            }
        }
    }

    private func removeNotification(_ id: String) {
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    // Core Location calls delegates on the run loop where the managers were initialized (main).
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            if manager === captureManager { continueCapture(manager) }
            if manager === self.manager { reconcile() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            if manager === captureManager { finishCapture(locations: locations) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            if manager === captureManager {
                cancelCapture()
                status = "Couldn’t get a fresh location. Try again at work."
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didStartMonitoringFor region: CLRegion) {
        let id = region.identifier
        MainActor.assumeIsolated {
            guard manager === self.manager, id.hasPrefix(regionPrefix) else { return }
            if id == registeringRegion { registeringRegion = nil }
            if id != settings?.regionID || !hasConsent ||
                (!isForeground && !canDeliverInBackground && !backgroundCheckPending) {
                stopRegion(region)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        let id = region.identifier
        let receivedAt = Date()
        MainActor.assumeIsolated {
            guard manager === self.manager, id == settings?.regionID else { return }
            if !isForeground, wantsBackgroundMonitoring, !checkingNotificationPermission {
                refreshNotificationPermission()
            }
            acceptArrival(ArrivalSignal(regionID: id, receivedAt: receivedAt))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        let id = region.identifier
        MainActor.assumeIsolated {
            if id == deferredArrival?.regionID { deferredArrival = nil }
            if id == settings?.regionID { withdraw() }
        }
    }

    nonisolated func locationManager(
        _ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error
    ) {
        let id = region?.identifier
        MainActor.assumeIsolated {
            guard manager === self.manager, settings != nil, id == nil || id == settings?.regionID else { return }
            registeringRegion = nil
            discardArrivals()
            status = "iOS couldn’t monitor the workplace. Use Today to clock in."
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
        let id = region.identifier
        MainActor.assumeIsolated {
            guard manager === self.manager, id == settings?.regionID, let candidate = record?.reminders.candidate,
                  let check = checkingRegion, check.candidateID == candidate.id else { return }
            checkingRegion = nil
            guard allowsForegroundPresentation(of: candidate) else { return }
            if let requestedCheck = check.permissionCheck, requestedCheck != notificationCheck {
                checkForegroundCandidate(candidate.id)
                return
            }
            if state == .inside && canReview(candidate) {
                visibleCandidate = candidate
            } else {
                withdraw(id: candidate.id)
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        guard notification.request.content.categoryIdentifier == reminderCategory else {
            return [.banner, .list, .sound]
        }
        // The inline Today card appears only after a fresh inside-state response.
        return []
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let request = response.notification.request
        let action = response.actionIdentifier
        let identifier = request.identifier
        let receivedAt = Date()
        guard request.content.categoryIdentifier == reminderCategory, identifier.hasPrefix(notificationPrefix),
              let id = UUID(uuidString: String(identifier.dropFirst(notificationPrefix.count))) else { return }
        await handleNotificationResponse(id: id, identifier: identifier, action: action, receivedAt: receivedAt)
    }

    private func handleNotificationResponse(id: UUID, identifier: String, action: String, receivedAt: Date) {
        removeNotification(identifier)
        if action == cancelReminderAction || action == UNNotificationDismissActionIdentifier {
            withdraw(id: id)
        } else if action == UNNotificationDefaultActionIdentifier, backgroundCandidate?.id == id {
            deferredDefaultTap = DefaultTap(candidateID: id, receivedAt: receivedAt)
            recheckDefaultTap()
        }
    }

    private func recheckDefaultTap() {
        guard isForeground, !checkingNotificationPermission, let tap = deferredDefaultTap else { return }
        deferredDefaultTap = nil
        guard Reminder.isFreshDeferredEvent(receivedAt: tap.receivedAt, now: Date()),
              let candidate = backgroundCandidate, candidate.id == tap.candidateID else { return }
        if canDeliverInBackground && canReview(candidate) {
            checkForegroundCandidate(candidate.id)
        } else {
            withdraw(id: candidate.id)
        }
    }
}
