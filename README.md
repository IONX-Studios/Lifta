# Spotter

Formerly LiftLog. The Xcode target, scheme and module are still named `LiftLog` so existing installs keep their data; only the name on the home screen changed.

iPhone gym tracker (SwiftUI + SwiftData, iOS 17+). Built in the cloud — no Mac needed.

## Build
Every push runs `.github/workflows/ios.yml` on a GitHub macOS runner:
1. `xcodegen generate` (project is defined in `project.yml`, no `.xcodeproj` in git)
2. Unit tests (`LiftLogTests`) on the iOS simulator
3. Unsigned `Spotter-unsigned.ipa`, downloadable from the run's Artifacts

## Watch app
`LiftLogWatch/` is written but not in `project.yml` yet (needs a paid Apple Developer account to install). Re-add the target to build it.

## Install on iPhone
- **Free Apple ID:** sideload the unsigned IPA with SideStore/AltStore (re-sign every 7 days).
- **Paid developer account ($99/yr):** add signing + TestFlight upload to the workflow. Needed for the Watch app.

## Layout
- `Logic.swift` — pure training rules (progression, rest suggestion, gym calibration, streaks, feedback). Tested.
- `Models.swift`, `Seed.swift` — SwiftData models, exercise library, templates.
- `Store.swift` — data actions (start/log/finish workout, prefill, stats) and the rest timer.
- Views: `HomeView`, `WorkoutView` (+ focus mode), `PlansView`, `ExercisesView` (+ how-to animation), `ProgressTab`, `Sheets`.

## Spotter additions
- `Theme.swift`: four themes (Ember, Volt, Ocean, Chalk), picked in Me. Solid surfaces only; Liquid Glass is turned off with `UIDesignRequiresCompatibility`.
- `WorkoutHub.swift`: the Workout tab (start from a split, my workouts, programs, exercise library), the split builder, and importing a workout a friend sent as a `spotter://workout?d=…` link.
- `Library.swift`: extra bodyweight, beginner and core exercises, easier → harder ladders, split slots, workout-link encoding. Tested.
- `Ranks.swift` / `RanksView.swift`: free ranks per muscle group (Chest, Back, Shoulders, Arms, Legs, Core) and overall, Iron → Titan. Tested.
- `Monetization.swift`: Spotter Pro ($4.99/month, removes ads) with StoreKit 2, and placeholder ads (banners plus one full-screen ad after a saved workout).
- `MeView.swift`: Me tab (rank, theme, Pro, settings) and the Crew tab.

## Before the App Store release
1. Paid Apple Developer account; add signing to the workflow.
2. App Store Connect: create the auto-renewable subscription `app.spotter.pro.monthly` at $4.99/month.
3. Ads: add the Google Mobile Ads package, `GADApplicationIdentifier` and `SKAdNetworkItems` to Info.plist, and real ad unit ids. Swap the placeholder views in `Monetization.swift` (`AdBanner`, `InterstitialAd`) for AdMob ones.
4. Crew: add the CloudKit capability and container, then build live sessions, the machine hand-off alert, the feed and leaderboards on it.
