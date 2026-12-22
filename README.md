# FitTrack

Personal, offline workout logger for iPhone + Apple Watch that will learn to recognise exercises from Watch motion data.
Built for one person's own use, not for the App Store. Fully offline: no backend, accounts or analytics.

## Layout

```
project.yml              XcodeGen spec (the .xcodeproj is generated, not committed)
Config/                  Signing: Signing.xcconfig + your own git-ignored Signing.local.xcconfig
Apps/iOSApp/             iPhone app (SwiftUI)
Apps/WatchApp/           Apple Watch app (SwiftUI), embedded in the iPhone app
Packages/FitnessKit/     Shared code
  DomainModels           State machines, preferences
  DesignSystem           Color/type/spacing tokens, shared components
  Storage                SQLite (GRDB): migrations, exercise catalogue, search, routines + templates
Docs/ADRs/               Architecture decision records
scripts/build.sh         Generate + test + build both targets for the simulator
```

## Build

```
brew install xcodegen      # once
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig   # once, then set your team ID
scripts/build.sh           # tests + simulator builds
xcodegen generate && open FitnessTracker.xcodeproj
```

## Run on your iPhone and Watch (free Apple ID)

1. iPhone and Watch: Settings → Privacy & Security → Developer Mode → On (restart when asked).
2. Plug the iPhone into the Mac, open the project, pick the **FitTrack** scheme and your iPhone, press Run.
3. First time only: iPhone → Settings → General → VPN & Device Management → trust your developer certificate.
4. The Watch app installs with the iPhone app (or from the Watch app on the iPhone → Available Apps).
5. Free signing expires after 7 days: press Run again to reinstall. Your data is kept.

## Milestones

- [x] M0 Project foundation
- [x] M1 Offline exercise library
- [x] M2 Routine builder
- [~] M3 Watch workout + manual logger (built and simulator-tested; physical Watch test pending)
- [~] M4 Watch ↔ iPhone sync (built; idempotency and disconnect/reconnect covered by tests; device test pending)
- [x] M5 Calibration dashboard (readiness rules, coverage, review, raw data controls, research export; `tools/read_ftmc.py`)
- [ ] M6+ ML (after real data exists)
