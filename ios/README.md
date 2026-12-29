# Personal Health Analytics · V7 Alpha

Native iPhone companion to BP Tracker (iOS 17+). Apple Health is the primary, read-only data source; computation stays on device. This branch does not modify the production web app or its storage. No actual user records, cloud backend, AI service or telemetry are included.

## Run on a Mac
1. Install Xcode from the Mac App Store; open `ios/HealthAnalytics.xcodeproj`.
2. Select the HealthAnalytics target, Signing & Capabilities. Choose your Apple developer team and a unique bundle identifier as needed. The HealthKit capability and read purpose string are already configured. Xcode may need a developer account/provisioning profile that supports HealthKit.
3. Choose the iPhone as the run destination and Run. Accept any on-device developer-mode/signing instructions from Xcode.
4. In the installed app, tap **连接 Apple Health（只读）**. Approve only the data categories you want to share. The app never requests write permission. An empty result can mean either no data or permission withheld.
5. Read 7/30/90 days. Under **旧版记录**, optionally select an existing BP Tracker JSON backup from Files. That import is session-only, not written to Apple Health or persisted by the app; the original backup remains intact.

## Analysis contract
- BP readings are paired via HealthKit blood-pressure correlations, never guessed from independent systolic/diastolic samples. Per-day summaries are equally weighted. Duplicate UUIDs are ignored; equivalent readings from different source apps may still need review.
- Pulse pressure = systolic − diastolic. Morning is 04:00–11:59 and evening 18:00–23:59 in the device's current time zone; this does not assert resting state or medication timing. Time comparisons require both groups on the same day.
- Correlation uses Pearson r with at least 10 paired dates and nonzero variance. Points are still visible when data is insufficient. It is descriptive and does not adjust for confounders, autocorrelation, or time trends. No clinical thresholds or medication recommendations are generated.
- Prior-night sleep is recorded asleep time from 18:00 the previous day to the first morning BP; overlapping intervals are unioned. Missing sleep is not zero. Time asleep may be incomplete across sources.
- Prior-day steps use HealthKit daily cumulative statistics, not a raw sum of overlapping samples. Same-day weight and resting heart rate are day-level values, not assumed to predate BP. Missing values are omitted, not zero-filled.
- Historical JSON records remain a separate cohort. The medication comparison only uses same-date, explicitly resting, before/after records. It is not an estimate of medication effect.

## Tests
On a Mac:
```sh
swiftc HealthAnalytics/Analytics.swift HealthAnalytics/Legacy.swift Tests/main.swift -o /tmp/health-analytics-tests
/tmp/health-analytics-tests
xcodebuild -project HealthAnalytics.xcodeproj -target HealthAnalytics -sdk iphonesimulator CODE_SIGNING_ALLOWED=NO build
```
Real-device permission and data-source verification is still required. Test fixture data is synthetic.

## Roadmap
1. Confirm device build, authorization and matching values against Apple Health.
2. Add explicit medication selection, per-medication authorization and dose-event reading using iOS 26+ HealthKit Medications API (separate from the general permissions), and paired pre/post timing. Never infer a missed dose from an absent record. Apple Health remains responsible for reminders.
3. Add provenance views, persistent local annotations, source filtering and opt-in local reports. Explore advanced associations only after verifying adequate data and confounder handling.
4. Consider AI-assisted explanation only with explicit user choice about what data is shared; default remains fully local.

Official references: https://developer.apple.com/documentation/healthkit/setting-up-healthkit ; https://developer.apple.com/documentation/healthkit/hkcorrelationquery ; https://developer.apple.com/videos/play/wwdc2025/321/
