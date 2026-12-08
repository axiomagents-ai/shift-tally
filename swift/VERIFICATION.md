# Shift Tally release-v1 native verification

The Xcode project and Swift source are staged for Apple-platform verification. The local host is Linux aarch64. No toolchain was installed and no app was deployed or distributed.

| Command from `release-v1/swift` | Observed result |
| --- | --- |
| `uname -sm` | `Linux aarch64`. |
| `command -v swift swiftc xcodebuild xcrun` | No paths returned. |
| `python3 generate_xcodeproj.py` | Exit 0. Wrote the Xcode project and shared scheme. |
| `python3 generate_xcodeproj.py --check` | Exit 0. Both checked-in outputs match the generator. |
| `python3 ../qa/reference_fixtures.py` | Exit 0. The independent reference script reported nine overnight, daylight-saving and gross-pay fixture results. |
| `swift test` | Exit 127, `swift: command not found`. The 27 XCTest methods are uncompiled and unrun. |
| `xcodebuild -list -project ShiftTally.xcodeproj` | Exit 127, `xcodebuild: command not found`. Native target loading, build, simulator and device behavior remain unverified. |

Local Python checks parsed the generated project, scheme, and Info.plist and checked inclusion of all six app Swift sources, the local package library, the iOS 17 iPhone target, and the two location purpose strings. The target declares no app entitlements or background mode. A Python/Pygments lexical check found balanced delimiters and clean trailing whitespace in 16 Swift files. Core Swift files import Foundation only. The app’s Core Location use is in the workplace module. Source checks confirmed the recovery-only workplace opt-out hookup, the app delegate and scene and ledger forwarding, and import-time and pre-commit restore validation.

An independent Python Decimal check returned 501 and 502 minor units for 30 minutes at rates of 1,001 and 1,003 minor units per hour. It returned 3,498 and 11,494 for the 105 and 345 minute portions of the overnight fixture at 1,999 per hour, and 14,993 when rounding the combined 450-minute calculation once. These checks establish reference amounts. The Swift source includes XCTest cases for the rounding rule, matching CSV gross, rejection of future-dated imports, and preservation of an eligible open shift and break in a restore.

See [build steps](README.md), [release QA gates](../qa/Release-Gates.md), and [workplace integration notes](../privacy/Workplace-Reminders-Implementation.md). On Apple tooling, exercise an in-place v1 log upgrade, pay-period settings and half-cent report export, bad backup and unreadable-store recovery including workplace deletion, offline relaunch, and both notification flows. Lock-screen delivery, background geofence behavior, accessibility with real controls, and local OS file protection need platform evidence.
