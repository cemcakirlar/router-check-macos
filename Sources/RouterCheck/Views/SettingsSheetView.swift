import SwiftUI

public struct SettingsSheetView: View {
    @Bindable public var store: RouterStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft = SettingsDraft()
    @State private var selectedTab: SettingsTab = .general

    public init(store: RouterStore) {
        self.store = store
    }

    private var errorMessage: String? {
        draft.saveErrorMessage ?? store.configErrorMessage
    }

    private var saveBlockedReason: String? {
        draft.saveBlockedReason(in: store)
    }

    public var body: some View {
        VStack(spacing: 0) {
            header

            TabView(selection: $selectedTab) {
                GeneralSettingsTab(draft: $draft)
                    .tabItem {
                        Label(SettingsTab.general.title, systemImage: SettingsTab.general.systemImage)
                            .accessibilityIdentifier(SettingsTab.general.accessibilityIdentifier)
                    }
                    .tag(SettingsTab.general)

                StartupSettingsTab(draft: $draft)
                    .tabItem {
                        Label(SettingsTab.startup.title, systemImage: SettingsTab.startup.systemImage)
                            .accessibilityIdentifier(SettingsTab.startup.accessibilityIdentifier)
                    }
                    .tag(SettingsTab.startup)

                RouterSettingsTab(draft: $draft)
                    .tabItem {
                        Label(SettingsTab.router.title, systemImage: SettingsTab.router.systemImage)
                            .accessibilityIdentifier(SettingsTab.router.accessibilityIdentifier)
                    }
                    .tag(SettingsTab.router)

                AboutSettingsTab()
                    .tabItem {
                        Label(SettingsTab.about.title, systemImage: SettingsTab.about.systemImage)
                            .accessibilityIdentifier(SettingsTab.about.accessibilityIdentifier)
                    }
                    .tag(SettingsTab.about)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            footer
        }
        .frame(minWidth: 480, idealWidth: 560, minHeight: 600, idealHeight: 650)
        .onAppear {
            draft = SettingsDraft(config: store.config)
            selectedTab = .general
        }
    }

    private var header: some View {
        HStack {
            Text("Ayarlar")
                .font(.headline)
                .fontWeight(.bold)
                .accessibilityIdentifier("settings.title")

            Spacer()

            Button(action: cancel) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .help("Kapat (Esc)")
            .accessibilityLabel("Ayarları kapat")
            .accessibilityHint("Kaydedilmemiş değişiklikleri iptal edip pencereyi kapatır.")
            .accessibilityIdentifier("settings.close")
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            if let errorMessage {
                SettingsErrorBanner(message: errorMessage)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                    .accessibilityIdentifier("settings.error")
            }

            Divider()

            HStack(spacing: 12) {
                Button("İptal", action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("settings.cancel")

                Spacer()

                if let saveBlockedReason {
                    Text(saveBlockedReason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.blockedReason")
                }

                Button("Kaydet") {
                    if draft.save(to: store) {
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(saveBlockedReason != nil)
                .help(saveBlockedReason ?? "Ayarları kaydet")
                .accessibilityIdentifier("settings.save")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.bar)
        }
    }

    private func cancel() {
        draft.revertThemePreview(in: store)
        dismiss()
    }
}

private struct SettingsErrorBanner: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.red.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
