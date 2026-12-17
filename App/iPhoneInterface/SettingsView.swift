import SwiftUI
import AppCore
import MapStyle

struct SettingsView: View {
    @Bindable var model: PhoneViewModel
    @State private var showDeleted = false

    var body: some View {
        let s = model.strings
        @Bindable var settings = model.settings
        return NavigationStack {
            Form {
                Section(s(.language)) {
                    Picker(s(.language), selection: $settings.languagePreference) {
                        Text(s(.languageSystem)).tag(LanguagePreference.system)
                        Text("English").tag(LanguagePreference.english)
                        Text("العربية").tag(LanguagePreference.arabic)
                    }
                }
                Section(s(.theme)) {
                    Picker(s(.theme), selection: $settings.themePreference) {
                        Text(s(.themeAuto)).tag(MapThemePreference.auto)
                        Text(s(.themeDay)).tag(MapThemePreference.day)
                        Text(s(.themeNight)).tag(MapThemePreference.night)
                    }
                    .pickerStyle(.segmented)
                    Toggle(s(.mode3D), isOn: $settings.threeDimensional)
                    if model.settings.threeDimensional {
                        Text(s(.estimatedHeightsNote)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Toggle(isOn: Binding(get: { !model.snapshot.voiceMuted }, set: { _ in model.toggleVoice() })) {
                        Text(model.snapshot.voiceMuted ? s(.voiceOff) : s(.voiceOn))
                    }
                }
                Section(s(.privacy)) {
                    Toggle(s(.historyEnabled), isOn: $settings.historyEnabled)
                    Toggle(s(.rememberParking), isOn: $settings.rememberParking)
                    Button(s(.deleteHistory), role: .destructive) {
                        model.deleteHistory()
                        showDeleted = true
                    }
                }
                if model.container.configuration.simulatedLocationAllowed {
                    Section {
                        Toggle(s(.simulationMode), isOn: $model.simulatedGPS)
                    } footer: {
                        Text("Development builds only. Simulated fixes are labelled on iPhone and CarPlay and are never used to claim real-world verification.")
                    }
                }
                Section {
                    Text(s(.attribution))
                    Link("openstreetmap.org/copyright", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    Text(s(.noLiveTraffic)).foregroundStyle(.secondary)
                    if model.container.configuration.usesCommunityDemoServers {
                        Text("Using community demo servers (development).").foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle(s(.settings))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(s(.close)) { model.panel = .none } } }
            .alert(s(.historyDeleted), isPresented: $showDeleted) { Button("OK", role: .cancel) {} }
        }
        .onChange(of: model.settings.languagePreference) { _, _ in model.settingsChanged() }
        .onChange(of: model.settings.themePreference) { _, _ in model.settingsChanged() }
        .onChange(of: model.settings.threeDimensional) { _, _ in model.settingsChanged() }
        .onChange(of: model.settings.historyEnabled) { _, _ in model.settingsChanged() }
        .onChange(of: model.settings.rememberParking) { _, _ in model.settingsChanged() }
        .environment(\.layoutDirection, model.language.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}
