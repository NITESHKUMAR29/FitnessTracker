import SwiftUI
import DesignSystem
import DomainModels

struct SettingsView: View {
    @AppStorage(PreferenceKey.weightUnit) private var weightUnit = WeightUnit.kg
    @AppStorage(PreferenceKey.dominantHand) private var dominantHand = Hand.right
    @AppStorage(PreferenceKey.watchWrist) private var watchWrist = Hand.left
    @AppStorage(PreferenceKey.defaultRestSeconds) private var defaultRest = RestDuration.default
    @AppStorage(PreferenceKey.hapticsEnabled) private var hapticsEnabled = true
    @State private var showCalibration = DebugLaunch.openCalibration

    var body: some View {
        NavigationStack {
            Form {
                Section("Preferences") {
                    Picker("Weight unit", selection: $weightUnit) {
                        ForEach(WeightUnit.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker("Dominant hand", selection: $dominantHand) {
                        ForEach(Hand.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker("Watch wrist", selection: $watchWrist) {
                        ForEach(Hand.allCases) { Text($0.displayName).tag($0) }
                    }
                    Stepper(value: $defaultRest, in: RestDuration.range, step: 15) {
                        LabeledContent("Default rest", value: Self.format(seconds: defaultRest))
                    }
                    Toggle("Haptics", isOn: $hapticsEnabled)
                }

                Section {
                    NavigationLink("AI & calibration") { CalibrationView() }
                    NavigationLink("Privacy & permissions") { PrivacyView() }
                    NavigationLink("Backup") { BackupView() }
                }

                Section {
                    LabeledContent("Version", value: Self.appVersion)
                    LabeledContent("Network", value: "Not used")
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(isPresented: $showCalibration) { CalibrationView() }
        }
    }

    static func format(seconds: Int) -> String {
        let m = seconds / 60, s = seconds % 60
        return m > 0 ? String(format: "%d:%02d", m, s) : "\(s) sec"
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

struct PrivacyView: View {
    var body: some View {
        List {
            Section("What stays on your devices") {
                Text("Everything. FitTrack has no account, no server and no analytics. Workouts, routines, sensor recordings and your personal model are stored only on this iPhone and your Apple Watch.")
            }
            Section("Why each permission") {
                PermissionRow(title: "Workouts (Health)", detail: "Starting a workout session lets the Watch keep recording motion while the screen is off.", status: "Not requested yet")
                PermissionRow(title: "Heart rate (Health)", detail: "Optional. Adds intensity context to sets. Never used to guess weight.", status: "Not requested yet")
                PermissionRow(title: "Motion", detail: "Wrist motion is recorded only during workouts you start, to learn your exercises.", status: "Not requested yet")
            }
            Section {
                Text("Without these permissions you can still log workouts manually.")
                    .foregroundStyle(DSColor.secondaryText)
            }
        }
        .navigationTitle("Privacy & permissions")
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let status: String

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack {
                Text(title).font(DSFont.body.weight(.semibold))
                Spacer()
                StatusPill(status, systemImage: "circle.dashed")
            }
            Text(detail)
                .font(DSFont.caption)
                .foregroundStyle(DSColor.secondaryText)
        }
        .padding(.vertical, DSSpacing.xs)
    }
}

struct BackupView: View {
    var body: some View {
        Form {
            Section {
                NavigationLink("Export data") { CalibrationView() }
            } footer: {
                Text("Use \"Prepare research export\" to save a copy of the database and raw motion files to Files or iCloud Drive. Restore from a copy is not built yet.")
            }
        }
        .navigationTitle("Backup")
    }
}
