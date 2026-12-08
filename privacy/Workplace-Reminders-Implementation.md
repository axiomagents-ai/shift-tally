# Shift Tally ST-01 workplace arrival reminders

## Worker behavior

The optional iPhone feature starts off. In Today, the worker opens **Workplace reminders**, chooses scheduled weekdays and an arrival time for each, then saves their current location while at work. The one saved boundary has a 200 m radius. The worker can set an early offset of 0–120 minutes and a late offset of 5–120 minutes. The arrival schedule uses the time zone captured when the workplace is saved. An arrival window can span midnight. For daylight saving, a skipped arrival time moves to the next valid time and a repeated time uses its first occurrence.

Core Location reports an entry to the app. A reminder is eligible only if the callback arrives in a selected window, the two-minute delay fits inside that window, and the ledger has no active shift. One candidate survives at a time. An exit or **Cancel / Not working** clears the candidate and keeps the cooldown through the later of the window end and four hours after the planned reminder. This also means that a quick pass followed by a genuine arrival in the same window can yield no reminder. The candidate expires after ten minutes or at the window end, whichever comes first.

While Today is visible the app can show an inline reminder after iOS reports that the phone is still inside the boundary. An outside or unknown result clears the candidate. No reminder is inferred by opening the app while already inside. The worker can opt into delivery outside the app with **Background reminders**. The settings explain closed-app boundary checks and how to turn them off. **Allow Shift Tally notifications** is available first, including when location is set to When In Use. With alerts allowed, the separate **Allow background location** button can request Always access. Native alerts require an enabled background preference, Always location, Precise Location, and allowed alerts. In foreground-only mode the app unregisters the boundary when it goes to the background. The workplace alert is silent. The system notification reads “Shift Tally” and “Review your shift.” Its expanded actions include **Cancel / Not working**. Swiping away from Notification Center also asks iOS to report dismissal when supported. Tapping the alert opens the app. A cold open uses its regular initial Today screen, and a warm open keeps its existing tab. A tap received before the scene and permissions are ready waits in memory for revalidation. A fresh matching tap still needs an unexpired candidate, an inactive readable ledger and an iOS inside-state response. Dismissal clears the reminder immediately.

Exit, dismissal, schedule changes, an active shift, loss of required access, and expiry remove matching queued and delivered workplace notifications when the app can run. iOS can deliver a queued alert after an exit it failed to report, and may group or delay alerts. A delivered entry can remain visible in Notification Center until the app wakes to remove it. The in-app candidate expires even in that case. Timing and cold background relaunch depend on iOS, authorization, settings, radio conditions, and how the app last stopped. The two-minute delay and boundary state are approximate signals. They establish neither presence nor a time worked. Today’s manual clock actions and Week’s correction form remain the way to write shifts. This feature handles arrival only.

When background alert permission is being checked, the app leaves only a matching existing registration and its current eligible alert in place. It records no new background candidate and schedules no new alert during this check. It can hold one entry callback and one default tap in memory. Receipt times are useful for up to 15 seconds. A check that fails to resolve within five seconds of app execution closes the background path for that check. Once authorized, the app rechecks the boundary ID, receipt age, schedule and latest ledger. Before requesting or accepting an inside-state response for an inline card tied to background delivery, it requires a positive alert permission result. A new permission check hides that card until approval. If an earlier boundary query returns after a later permission check, the app requests a fresh state. Reminders created only for foreground use can appear with location access while alerts are pending or denied. Denial or disabled alerts clear background candidates, withdraw their alerts, and unregister the relevant region whenever the app is outside the foreground. Foreground use still needs location access. iOS can deliver a previously queued notification while the app is suspended, before it can observe or reconcile changes.

## Local data

The app asks for a fresh, precise one-shot fix on a deliberate **Save current location as workplace** tap. The callback keeps a single accepted latitude and longitude as the boundary center, alongside the weekly schedule, time zone, background delivery preference, and an opaque region identifier. The fix timestamp, other samples, distance traveled, and crossings are never written. Subsequent monitoring uses iOS region callbacks and coarse region state queries. App-managed notification state contains at most one opaque candidate ID with its proposed delivery and expiry, and one throttle deadline. The candidate also marks whether it can use background delivery. Before using a record from an older build, the app discards an unmarked candidate and clears its alert while keeping the saved workplace, schedule, and consent. Deadline state is pruned on subsequent lifecycle work. It is separate from work records and never appears in an export. The notification payload contains generic copy and opaque identifiers only.

The app writes this data atomically to `Application Support/ShiftTallyWorkplace/reminders-v1.json`, sets its containing directory to be excluded from backup before writing, and uses Data Protection until first user authentication after reboot. This permits handling an iOS background wake after the first unlock while the phone is locked. The app neither calls a server nor imports a geocoder, sharing, analytics, or cloud framework.

A separate Keychain item stores either a versioned grant tied to the opaque boundary ID or the value “off.” It contains no location, schedule, or deadline. The item is non-synchronizable and accessible after first unlock on this device. Apple allows same-device restoration of this keychain class. The boundary file itself is excluded from backup, and a grant without its matching boundary authorizes nothing. Missing, invalid, legacy, unreadable, or mismatched consent leaves monitoring disabled. A fresh explicit **Save current location as workplace** writes the protected boundary before committing its matching grant and enabling monitoring.

**Turn off and delete workplace** unregisters the region, clears in-memory state, and removes pending and delivered workplace alerts when the app can run. It writes the durable off marker before attempting file deletion. If writing the marker fails, it attempts to remove the old grant. If the workplace file survives deletion, the missing or revoked grant prevents re-registration across relaunch. An off marker with a leftover file triggers another deletion attempt on launch. If both consent revocation and file deletion fail, the app shows an error and asks the worker to disable location access in iPhone Settings and retry deletion. Detecting loss of all location access or full accuracy uses the same opt-out path. A downgrade to When In Use keeps foreground eligibility. Consent and cleanup operations never require the ledger.

## Engineering linkage

1. Add `App/WorkplaceReminders.swift` to the iOS 17+ app target. `Sources/ShiftTallyCore/WorkplaceReminderPolicy.swift` and its tests are discovered automatically by the existing Swift package. Link its existing `ShiftTallyCore` product to the app. The app source imports CoreLocation, Security for its app-local Keychain item, and UserNotifications. No remote push entitlement, background location updates capability, location update background mode, map service, or Apple account is needed for simulator assembly.
2. Add the following strings to the iOS target’s generated or explicit Info.plist. Localize them with the app if needed.

   | Key | Value |
   | --- | --- |
   | `NSLocationWhenInUseUsageDescription` | Shift Tally uses your location when you choose to save a workplace and uses its boundary to show optional arrival reminders. |
   | `NSLocationAlwaysAndWhenInUseUsageDescription` | If you enable background reminders, Shift Tally uses your saved workplace boundary to remind you near your scheduled arrival while the app is closed. |

3. In the app’s existing `UIApplicationDelegate.application(_:didFinishLaunchingWithOptions:)`, call `WorkplaceRemindersLifecycle.start` before returning. For a SwiftUI-only shell, add a `UIApplicationDelegateAdaptor` to the app and call it from that delegate. Inject a **read-only loader of the current on-disk ledger** that throws for an unreadable ledger. Use the same `LedgerFile` factory as `ShiftStore`, currently `Application Support/ShiftTally/ledger.json`. Do not pass a captured ledger snapshot, or replace an inaccessible file with an empty ledger. Early initialization covers a location-triggered or notification-action launch even if the Today view is absent.

   ```swift
   @MainActor
   final class ShiftAppDelegate: NSObject, UIApplicationDelegate {
       func application(
           _ application: UIApplication,
           didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
       ) -> Bool {
           WorkplaceRemindersLifecycle.start {
               let root = try FileManager.default.url(
                   for: .applicationSupportDirectory, in: .userDomainMask,
                   appropriateFor: nil, create: false
               )
               return try LedgerFile(
                   url: root.appendingPathComponent("ShiftTally", isDirectory: true)
                       .appendingPathComponent("ledger.json")
               ).load()
           }
           return true
       }
   }
   ```

4. Mount `WorkplaceRemindersView(ledger: ledger)` in Today. Mount `WorkplaceRemindersRecoveryView()` on the unreadable-ledger screen. Its delete control opens no setup or permission prompt and works without constructing a ledger. At the scene root, forward `scenePhase` and `store.ledger` independently of the selected tab or ledger error screen. Use the initial callback so permissions are checked at the first activation. End-to-end behavior depends on these hooks.

   ```swift
   @Environment(\.scenePhase) private var scenePhase
   @UIApplicationDelegateAdaptor(ShiftAppDelegate.self) private var appDelegate

   // Modifiers on the root view:
   .onChange(of: scenePhase, initial: true) { _, phase in
       WorkplaceRemindersLifecycle.sceneDidChange(phase)
   }
   .onChange(of: store.ledger, initial: true) { _, ledger in
       WorkplaceRemindersLifecycle.ledgerDidChange(ledger)
   }
   ```

5. One object owns the app-wide `UNUserNotificationCenter.delegate`. The lifecycle registers the workplace category alongside existing categories and waits for registration before queueing an alert. Pass any other launch-defined categories through `otherNotificationCategories:` to avoid competing calls to `setNotificationCategories`. The delegate suppresses only the workplace foreground banner. Other notifications can present banner, list, and sound according to their content and system settings. Unrelated actions stay untouched. If another module requires custom handling for its notification actions, route both through a single shared delegate. Keep other reminders on separate request IDs. Workplace cleanup targets its own identifier prefix only. **Missed clock-out** uses a separate notification ID and sets its own sound. Either feature can request the initial app-wide alert and sound grant. Verify **Missed clock-out** with workplace reminders enabled and disabled.

One physical boundary keeps setup, storage, and registration failure handling simple. A shorter delay can produce more pass-by prompts, and a longer delay can miss more real arrivals. Waiting for a fresh in-app boundary state is feasible only while the app can execute. Background delivery therefore uses a delayed system notification that the app cancels on a reported exit. An instant alert would cover more entries at the cost of more false positives. Continuous location would collect extra location samples. For rollback, use **Turn off and delete workplace** on enrolled phones before removing the feature from an installed build.

## Verification

On Linux aarch64, `swift test` and `xcodebuild -version` each exited 127 because the commands are absent. The Swift source, 13 reminder XCTest cases, and iOS integration remain uncompiled and unrun. Five regression cases cover failed-deletion relaunch with a persisted off marker, invalid/missing/mismatched consent, a deferred cold-start receipt, a cold default tap near the candidate expiry, and alert permission gating for background, foreground-only, and unmarked candidates. The tests model weekday windows, overnight windows, daylight saving, delay and expiry, active-shift suppression, cancellation, stale IDs, and throttle persistence. An independent Python reference passed 11 schedule and expiry fixtures using hypothetical event times. Static lexical, whitespace, location scope, notification coexistence, and browser permission scans passed. The Python and source checks exercised no Swift or Apple APIs.

On a supported iPhone, check a fresh install for no unsolicited permission prompts, each grant and downgrade path, opt-out and permission revocation while a reminder is pending, receipt and cancellation of a real local alert on the lock screen, pass-by with an exit before and after delivery, and an out-of-window arrival. Verify the foreground prompt, manual or active-shift suppression, background relaunch, stale alert taps, and coexistence with the missed-clock-out alert. Simulate a failed boundary-file delete, relaunch, and verify the old file cannot register or schedule an alert. Delete the workplace from the unreadable-ledger screen. Exercise a cold background entry and cold default tap while the alert setting read is pending, then allow and deny in separate runs. Activate the Today view during that wait and drive an inside-state result before permission resolves. Require the background candidate to produce an inline card only after approval and a fresh eligible region check. Test a foreground-only arrival with alerts denied and confirm that an unmarked legacy candidate clears without losing the saved workplace. Repeat with an exit, an active or unreadable ledger, and an expired deferred signal before resolution. Verify existing registration stability across normal phase changes and that an unauthorized background wake writes no candidate. Repeat after force-quitting, rebooting, denying notifications, and disabling Background App Refresh. Verify the backup exclusion flag and inspect the app container before and after opt-out. Compare ledger snapshots after opening, ignoring, and canceling alerts. These checks need a simulator or device as appropriate.

[Apple location permissions](https://developer.apple.com/documentation/CoreLocation/requesting-authorization-to-use-location-services) · [Region monitoring behavior](https://developer.apple.com/library/archive/documentation/UserExperience/Conceptual/LocationAwarenessPG/RegionMonitoring/RegionMonitoring.html) · [Precise Location](https://developer.apple.com/documentation/corelocation/cllocationmanager/accuracyauthorization) · [Notification delegate](https://developer.apple.com/documentation/UserNotifications/UNUserNotificationCenterDelegate) · [Notification categories](https://developer.apple.com/documentation/usernotifications/unusernotificationcenter/setnotificationcategories(_:))

[Apple app-wide notification permission](https://developer.apple.com/documentation/UserNotifications/asking-permission-to-use-notifications)
[Apple Keychain device-only accessibility](https://developer.apple.com/documentation/security/restricting-keychain-item-accessibility)
