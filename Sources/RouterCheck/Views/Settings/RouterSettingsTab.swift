import SwiftUI

struct RouterSettingsTab: View {
    @Binding var draft: SettingsDraft

    private let hostFormatHelp = "Kabul edilen biçimler: 192.168.0.1, 192.168.0.1:8080, router.local veya [fe80::1]:8080. http:// gibi şema, yol, sorgu, @ kullanıcı bilgisi ve boşluk/kontrol karakterleri kabul edilmez."

    var body: some View {
        Form {
            Section("Router Bağlantısı") {
                TextField("Router IP / Host", text: $draft.routerIp)
                    .textFieldStyle(.roundedBorder)
                    .help(hostFormatHelp)
                    .accessibilityIdentifier("settings.host")

                if let hostValidationError = draft.hostValidationError {
                    Text(hostValidationError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("settings.hostValidation")
                }

                Text(hostFormatHelp)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                SecureField("Router Şifresi", text: $draft.routerPassword)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("settings.password")

                Text("Şifre macOS Anahtar Zinciri'nde saklanır; yapılandırma dosyasına yazılmaz.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
