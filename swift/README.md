# Shift Tally for iPhone

ST-01 release-v1 source. Shift Tally starts with an empty log and works offline. The iPhone target requires iOS 17 or later. The Foundation engine and tests run as a separate Swift package.

## Build and test

Open [ShiftTally.xcodeproj](ShiftTally.xcodeproj) in Xcode 15 or later. Choose the **ShiftTally** scheme and an iPhone simulator, then run. The project links the local `ShiftTallyCore` package and includes the workplace reminders source and [Info.plist](App/Info.plist).

From this directory on a Mac with Xcode and an installed iPhone simulator runtime:

```sh
swift test
xcodebuild -project ShiftTally.xcodeproj -scheme ShiftTally -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

To rebuild the checked-in project from the app sources, run `python3 generate_xcodeproj.py`. Use `python3 generate_xcodeproj.py --check` to compare the generated project and shared scheme without writing. The project uses `com.axiomworkflow.shifttally` as its local assembly identifier. An upgrade can read the old on-device log when the previous app and release use the same iOS app identity and retain the same container. A fresh installation has a separate container. Signing, store assets and distribution setup are outside this source assembly.

## Clock and corrections

- **Today** shows clock status, live elapsed net time, and separate elapsed, unpaid break and net day totals. Clocking out ends an open break at the same instant. A completed last shift is available for correction from Today if it contributes to the day.
- **Pay Period** shows the amount of each shift that falls inside the selected range. Tap a shift to view its full dates and edit its breaks. Add a missed shift from Today or Pay Period. Overnight entries use the actual dates. The repeated fall-back hour offers both occurrences with their UTC offsets.
- Reversed, future or overlapping times are rejected without changing the log. Touching endpoints are allowed. A completed shift can be removed after confirmation. **Undo** reverses the most recent saved correction, add, removal or restore until the next saved change or app relaunch.

## Pay periods and estimates

- The default is Monday-start weekly. Choose weekly or every two weeks with any known pay-period start date in **Settings → Edit pay settings**, or use calendar months. Today and pay period boundaries use the device's current Gregorian calendar time zone. Stored punches are absolute instants, so using another time zone can move a shift between displayed periods.
- Set one optional current hourly rate. It applies to all displayed periods. Gross is an estimate before taxes, overtime and deductions. The engine stores integer minor units and computes with Decimal. It rounds the entire period once, half up, at the currency precision. At USD or CAD 10.01 per hour, 30 minutes estimates 5.01.
- Supported currency codes appear in the picker. ISK, JPY and KRW have zero decimal places. BHD, KWD and OMR have three. All other offered currencies have two. No currency conversion occurs.
- **Share period CSV** opens the system share sheet. The CSV includes a period-total row and one row per contributing shift, with UTC timestamps, elapsed, unpaid and net seconds, and the same integer gross shown in Pay Period. The summary includes currency and precision when a rate is set. An open shift is a snapshot through the displayed export time. Use a backup to retain individual break records.

## Local data and reminders

- **Save backup to Files** creates a versioned JSON copy of shifts, breaks and pay settings. **Restore backup** validates it as a complete replacement and shows a confirmation. A bad file, future shift or break time, or a failed write leaves the existing log in place. Version 1 trial ledgers load with default pay settings and migrate on the next successful save. A version 2 backup also restores pay settings. Restore is available from the recovery screen if the existing file is unreadable.
- The live log is an atomic, backup-excluded Application Support file. On iOS it is protected until first device unlock after reboot. User-selected file exports can leave the device through the chosen share or Files destination. Backups and CSV contain no workplace settings or location history.
- The optional **Clock-out reminder** is off by default. An explicit opt-in requests local notifications. A running shift can schedule one generic note 12 hours after clock-in. An overdue shift also has a Today notice. Clock-out removes pending reminders. The notification never punches.
- **Workplace reminders** are separate and optional. The settings and eligible prompt are reachable above the main tabs. The prompt directs the worker to **Today → Clock In**. Automatic events and taps cannot change the clock. The unreadable-log screen also allows workplace deletion. [Workplace implementation](../privacy/Workplace-Reminders-Implementation.md)

See [Verification](VERIFICATION.md) for actual Linux evidence and outstanding Apple-platform checks.
