import SwiftUI

struct GeneralSettingsTab: View {
    @Binding var draft: SettingsDraft

    var body: some View {
        Form {
            Section("Görünüm") {
                Picker("Görünüm Teması", selection: $draft.themeMode) {
                    Text("Sistem").tag(ThemeMode.system)
                    Text("Koyu").tag(ThemeMode.dark)
                    Text("Açık").tag(ThemeMode.light)
                }
                .onChange(of: draft.themeMode) { _, newTheme in
                    RouterStore.applyThemeMode(newTheme)
                }

                Text("Tema seçimi hemen önizlenir; İptal ederseniz kayıtlı tema geri yüklenir.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Yoklama & Yenileme Aralığı") {
                LabeledContent("Aralık:") {
                    HStack(spacing: 8) {
                        TextField("", value: $draft.refreshIntervalMinutes, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                            .labelsHidden()
                            .accessibilityLabel("Yoklama aralığı (dakika)")
                            .accessibilityIdentifier("settings.interval")

                        Stepper("", value: $draft.refreshIntervalMinutes, in: AppConfig.minimumRefreshIntervalMinutes...AppConfig.maximumRefreshIntervalMinutes)
                            .labelsHidden()
                            .accessibilityLabel("Yoklama aralığı adımları")
                            .accessibilityIdentifier("settings.intervalStepper")

                        Text("dakika")
                            .foregroundStyle(.secondary)

                        Spacer()
                    }
                }

                LabeledContent("Hızlı Seçim:") {
                    HStack(spacing: 6) {
                        ForEach(SettingsDraft.intervalPresets, id: \.self) { mins in
                            Button("\(mins) dk") {
                                draft.refreshIntervalMinutes = mins
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(draft.refreshIntervalMinutes == mins ? .accentColor : .secondary)
                            .accessibilityIdentifier("settings.preset.\(mins)")
                        }
                        Spacer()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
