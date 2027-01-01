import SwiftUI
import AppKit

struct AboutSettingsTab: View {
    private let appVersion = AppVersion.current

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    appIcon

                    Text("Router Check")
                        .font(.title2)
                        .fontWeight(.semibold)

                    Text(appVersion.aboutDisplay)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("settings.about.version")

                    Text("ZTE 4G/5G mobil router'ları için yerel ağ üzerinden çalışan sinyal izleme ve tanılama uygulaması.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("MIT Lisansı altında açık kaynak olarak dağıtılır.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.about.license")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var appIcon: some View {
        if let icon = NSApplication.shared.applicationIconImage {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 80, height: 80)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "wifi.router")
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 80, height: 80)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}
