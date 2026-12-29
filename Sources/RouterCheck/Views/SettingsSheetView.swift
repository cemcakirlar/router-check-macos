import SwiftUI

public struct SettingsSheetView: View {
    @Bindable public var store: RouterStore
    @Environment(\.dismiss) private var dismiss

    @State private var routerIp: String = ""
    @State private var routerPassword: String = ""
    @State private var refreshIntervalMinutes: Int = AppConfig.minimumRefreshIntervalMinutes
    @State private var autoRefreshOnStartup: Bool = true
    @State private var showWindowOnStartup: Bool = true
    @State private var themeMode: ThemeMode = .system
    @State private var saveErrorMessage: String?

    public init(store: RouterStore) {
        self.store = store
    }

    private let hostFormatHelp = "Kabul edilen biçimler: 192.168.0.1, 192.168.0.1:8080, router.local veya [fe80::1]:8080. http:// gibi şema, yol, sorgu, @ kullanıcı bilgisi ve boşluk/kontrol karakterleri kabul edilmez."

    private var hostValidationError: String? {
        RouterHostValidator.validationMessage(for: routerIp)
    }

    private var settingsSaveBlockedReason: String? {
        if store.isRecoveryOperationActive {
            return "Kurtarma veya bağlantı geri yükleme sürerken ayarlar kaydedilemez."
        }
        if store.isActionInFlight || store.pendingConfirmation != nil {
            return "İşlem sürerken ayarlar kaydedilemez."
        }
        if store.isReconnectingAfterSettingsChange {
            return "Yeni router bağlantısı kuruluyor; ayarlar şimdi kaydedilemez."
        }
        return nil
    }

    public var body: some View {
        VStack(spacing: 18) {
            HStack {
                Label("Router ve Uygulama Ayarları", systemImage: "gearshape.fill")
                    .font(.headline)
                Spacer()
                Button {
                    // Revert live theme change if cancelled
                    RouterStore.applyThemeMode(store.config.themeMode)
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .help("Ayarları kapat")
                .accessibilityLabel("Ayarları kapat")
                .accessibilityHint("Kaydedilmemiş değişiklikleri iptal edip pencereyi kapatır.")
                .accessibilityIdentifier("settings.close")
            }

            Divider()

            Form {
                Section("Router Bağlantısı") {
                    TextField("Router IP / Host", text: $routerIp)
                        .textFieldStyle(.roundedBorder)
                        .help(hostFormatHelp)
                        .accessibilityIdentifier("settings.host")

                    if let hostValidationError {
                        Text(hostValidationError)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }

                    Text(hostFormatHelp)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    SecureField("Router Şifresi", text: $routerPassword)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("settings.password")
                }

                Section("Yoklama & Yenileme Aralığı") {
                    LabeledContent("Aralık:") {
                        HStack(spacing: 8) {
                            TextField("", value: $refreshIntervalMinutes, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 70)
                                .labelsHidden()
                                .accessibilityLabel("Yoklama aralığı (dakika)")
                                .accessibilityIdentifier("settings.interval")

                            Stepper("", value: $refreshIntervalMinutes, in: AppConfig.minimumRefreshIntervalMinutes...AppConfig.maximumRefreshIntervalMinutes)
                                .labelsHidden()
                                .accessibilityLabel("Yoklama aralığı adımları")
                                .accessibilityIdentifier("settings.intervalStepper")

                            Text("dakika")
                                .foregroundColor(.secondary)

                            Spacer()
                        }
                    }

                    LabeledContent("Hızlı Seçim:") {
                        HStack(spacing: 6) {
                            ForEach([1, 2, 5, 10, 15, 30], id: \.self) { mins in
                                Button("\(mins) dk") {
                                    refreshIntervalMinutes = mins
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(refreshIntervalMinutes == mins ? .accentColor : .secondary)
                                .accessibilityIdentifier("settings.preset.\(mins)")
                            }
                            Spacer()
                        }
                    }

                    Toggle("Başlangıçta otomatik yoklamayı başlat", isOn: $autoRefreshOnStartup)
                }

                Section("Görünüm & Başlangıç Davranışı") {
                    Picker("Görünüm Teması", selection: $themeMode) {
                        Text("Sistem").tag(ThemeMode.system)
                        Text("Koyu").tag(ThemeMode.dark)
                        Text("Açık").tag(ThemeMode.light)
                    }
                    .onChange(of: themeMode) { _, newTheme in
                        RouterStore.applyThemeMode(newTheme)
                    }

                    Toggle("Başlangıçta ana pencereyi aç", isOn: $showWindowOnStartup)
                        .help("Kapalıyken uygulama açıldığında pencere görünmez, yalnızca menü çubuğundan çalışır.")
                }
            }
            .formStyle(.grouped)

            if let errorMessage = saveErrorMessage ?? store.configErrorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(errorMessage)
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

            HStack {
                Button("İptal") {
                    RouterStore.applyThemeMode(store.config.themeMode)
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("settings.cancel")

                Spacer()

                if let blockedReason = settingsSaveBlockedReason {
                    Text(blockedReason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button("Kaydet") {
                    let visibility: StartupVisibility = showWindowOnStartup ? .visible : .hidden
                    let saved = store.updateConfig(
                        ip: routerIp,
                        password: routerPassword,
                        intervalMinutes: AppConfig.sanitizedRefreshIntervalMinutes(refreshIntervalMinutes),
                        autoRefreshOnStartup: autoRefreshOnStartup,
                        mainWindowOnStartup: visibility.rawValue,
                        themeMode: themeMode.rawValue
                    )
                    if saved {
                        saveErrorMessage = nil
                        dismiss()
                    } else {
                        saveErrorMessage = store.configErrorMessage ?? settingsSaveBlockedReason ?? "Kaydetme engellendi."
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(settingsSaveBlockedReason != nil)
                .help(settingsSaveBlockedReason ?? "Ayarları kaydet")
                .accessibilityIdentifier("settings.save")
            }
        }
        .padding(20)
        .frame(minWidth: 480, minHeight: 460)
        .onAppear {
            routerIp = store.config.router_ip
            routerPassword = store.config.router_password
            refreshIntervalMinutes = store.config.refreshIntervalMinutes
            autoRefreshOnStartup = store.config.auto_refresh_on_startup
            showWindowOnStartup = (store.config.startupVisibility != .hidden)
            themeMode = store.config.themeMode
        }
    }
}
