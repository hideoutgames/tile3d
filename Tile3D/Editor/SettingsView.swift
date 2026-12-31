import SwiftUI

/// Preferences that apply to every project.
struct SettingsView: View {
    /// Called with the test models, right before the settings close themselves.
    let start: (NewProject) -> Void
    @Bindable private var settings = CanvasSettings.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Appearance", selection: $settings.appearance) {
                        ForEach(CanvasSettings.Appearance.allCases) { Text($0.title).tag($0) }
                    }
                }
                Section("Touch") {
                    Toggle("Draw with Finger", isOn: $settings.drawsWithFinger)
                    Toggle("Joystick", isOn: $settings.showsJoystick)
                    // Export always has one, so this does not depend on the switch.
                    LabeledContent("Joystick Speed") { JoystickSpeed().frame(maxWidth: 280) }
                    LabeledContent("Turning Speed") {
                        Slider(value: $settings.turningSpeed, in: 0.4...2, neutralValue: 1) { Text("Turning Speed") } minimumValueLabel: {
                            Image(systemName: "tortoise")
                        } maximumValueLabel: {
                            Image(systemName: "hare")
                        }
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 280)
                    }
                    NavigationLink("Gestures") { GesturesView().navigationTitle("Gestures") }
                }
                Section("Canvas") {
                    Toggle("Grid", isOn: $settings.showsGrid)
                    Toggle("Vertical Grid", isOn: $settings.showsVerticalGrid)
                    Toggle("Tile Edges", isOn: $settings.showsEdges)
                    Toggle("Light", isOn: $settings.isLit)
                    Toggle("Shadows", isOn: $settings.showsShadows)
                    Toggle("Night", isOn: $settings.showsNight)
                }
                Section("Layers") {
                    Toggle("Repeat Movement When Duplicating", isOn: $settings.repeatsMovement)
                    Toggle(isOn: $settings.asksToConvert) {
                        Text("Ask to Convert")
                        Text("Before you edit points, edges or faces of a shape")
                    }
                }
                Section("Modes") {
                    Toggle("Level Editor", isOn: $settings.showsLevels)
                    Toggle("Import Studio", isOn: $settings.showsImportStudio)
                }
                Section {
                    Button("Add Test Models") {
                        start(NewProject(project: .testModels(), name: String(localized: "Test Models")))
                        dismiss()
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: Self.version)
                    NavigationLink("Acknowledgements") { Acknowledgements() }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(role: .confirm) { dismiss() } } }
        }
        .presentationSizing(.form)
        .preferredColorScheme(settings.appearance.scheme)
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] ?? "") (\(info?["CFBundleVersion"] ?? ""))"
    }
}

private struct Acknowledgements: View {
    var body: some View {
        ScrollView {
            Text(Bundle.main.url(forResource: "Blocks License", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
        }
        .navigationTitle("Acknowledgements")
    }
}
