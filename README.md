# Lifta (repo: LiftLog)

iPhone gym tracker (SwiftUI + SwiftData, iOS 17+). Built in the cloud — no Mac needed.

## Build
Every push runs `.github/workflows/ios.yml` on a GitHub macOS runner:
1. `xcodegen generate` (project is defined in `project.yml`, no `.xcodeproj` in git)
2. Unit tests (`LiftLogTests`) on the iOS simulator
3. Unsigned `LiftLog-unsigned.ipa`, downloadable from the run's Artifacts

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
