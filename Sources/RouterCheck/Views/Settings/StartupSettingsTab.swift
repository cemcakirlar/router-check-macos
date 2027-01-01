import SwiftUI

struct StartupSettingsTab: View {
    @Binding var draft: SettingsDraft

    var body: some View {
        Form {
            Section("Başlangıç") {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Başlangıçta otomatik yoklamayı başlat", isOn: $draft.autoRefreshOnStartup)
                        .accessibilityIdentifier("settings.autoRefreshOnStartup")

                    Text("Uygulama açıldığında router yoklaması otomatik başlar. Bu seçenek bir sonraki açılışta geçerli olur; yoklamayı şimdi duraklatmak için ana penceredeki duraklat düğmesini kullanın.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Başlangıçta ana pencereyi aç", isOn: $draft.showWindowOnStartup)
                        .help("Kapalıyken uygulama açıldığında pencere görünmez, yalnızca menü çubuğundan çalışır.")
                        .accessibilityIdentifier("settings.showWindowOnStartup")

                    Text("Kapalıyken uygulama açıldığında pencere görünmez, yalnızca menü çubuğunda çalışır. Pencereyi menü çubuğundan, Dock simgesinden veya Cmd+, ile geri getirebilirsiniz.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
