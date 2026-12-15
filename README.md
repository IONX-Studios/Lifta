# Lifta

Formerly LiftLog. The Xcode target, scheme and module are still named `LiftLog` so existing installs keep their data; only the name on the home screen changed.

iPhone gym tracker (SwiftUI + SwiftData, iOS 17+). Built in the cloud — no Mac needed.

## Build
Every push runs `.github/workflows/ios.yml` on a GitHub macOS runner:
1. `xcodegen generate` (project is defined in `project.yml`, no `.xcodeproj` in git)
2. Unit tests (`LiftLogTests`) on the iOS simulator
3. Unsigned `Lifta-unsigned.ipa`, downloadable from the run's Artifacts

## Watch app
CI builds `LiftLogWatch` and launches it in the Watch simulator (screenshot in the run's Artifacts). It isn't embedded in the iPhone app, because SideStore can't install watch apps. With the paid account, add `- target: LiftLogWatch` to `LiftLog`'s dependencies in `project.yml`.

## Install on iPhone
- **Free Apple ID:** sideload the unsigned IPA with SideStore/AltStore (re-sign every 7 days).
- **Paid developer account ($99/yr):** add signing + TestFlight upload to the workflow. Needed for the Watch app.

## Layout
- `Logic.swift` — pure training rules (progression, rest suggestion, gym calibration, streaks, feedback). Tested.
- `Models.swift`, `Seed.swift` — SwiftData models, exercise library, templates.
- `Store.swift` — data actions (start/log/finish workout, prefill, stats) and the rest timer.
- Views: `HomeView`, `WorkoutView` (+ focus mode), `PlansView`, `ExercisesView` (+ how-to animation), `ProgressTab`, `Sheets`.

## Lifta additions
- `Theme.swift`: four themes (Ember, Volt, Ocean, Chalk), picked in Me. Solid surfaces only; Liquid Glass is turned off with `UIDesignRequiresCompatibility`.
- `WorkoutHub.swift`: the Workout tab (start from a split, my workouts, programs, exercise library), the split builder, and importing a workout a friend sent as a `spotter://workout?d=…` link.
- `Library.swift`: extra bodyweight, beginner and core exercises, easier → harder ladders, split slots, workout-link encoding. Tested.
- `Ranks.swift` / `RanksView.swift`: free ranks per muscle group (Chest, Back, Shoulders, Arms, Legs, Core) and overall, Iron → Titan. Tested.
- `Monetization.swift`: Lifta Pro ($4.99/month, removes ads) with StoreKit 2, and placeholder ads (banners plus a full-screen ad after every other saved workout).
- `MeView.swift`: Me tab (rank, theme, Pro, settings) and the Crew tab.
- `QuickLog.swift`: "Log fast", typed sets like `bench 185 8 8 6`. `Import.swift`: CSV exports (Strong, Hevy, FitNotes, others), notes and weigh-ins. Tested.
- `Recovery.swift`: when each muscle is ready, estimated pump, and volume advice from how long you take to recover. Tested.
- `Vitals.swift`: heart rate, activity, sleep and more from Apple Health, live and as an overview. Needs `Lifta-health.ipa`.
- `LiftLogWidget/TodayWidget.swift`: Home and Lock Screen widget, fed through the App Group (`Shared/WidgetData.swift`).
- `Lifta.storekit`: local copy of the Pro subscription for tests; nothing is charged.
- `Crew.swift` + `supabase/`: friends and feed. CI checks the access rules on a throwaway Postgres.

## Crew setup
1. Apply `supabase/migrations` to the Supabase project.
2. Supabase › Authentication › URL Configuration: add the redirect URL `spotter://auth`.
3. Authentication › Sign In / Providers: turn on email, Google and any others (each needs its own client id and secret, entered in Supabase only). The app shows whatever is on.
4. Authentication › Email Templates: put `{{ .Token }}` in the "Magic Link" and "Confirm signup" emails so people get a code. Add your own SMTP server before real use.
5. GitHub › Settings › Variables › Actions: `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY`. Without them the build only sends workouts by link.

## Before the App Store release
1. Paid Apple Developer account; add signing to the workflow.
2. App Store Connect: create the auto-renewable subscription `app.spotter.pro.monthly` at $4.99/month.
3. Ads: add the Google Mobile Ads package, `GADApplicationIdentifier` and `SKAdNetworkItems` to Info.plist, and real ad unit ids. Swap the placeholder views in `Monetization.swift` (`AdBanner`, `InterstitialAd`) for AdMob ones.
4. Turn on Apple under Supabase sign-in providers (required when Google sign-in is offered), and register the App Group and HealthKit for the app id.
