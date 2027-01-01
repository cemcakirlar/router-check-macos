import SwiftUI
import AppKit

public struct MenuBarPopoverView: View {
    @Bindable public var store: RouterStore
    @Environment(\.openWindow) private var openWindow
    @State private var isTechnicalErrorExpanded = false
    private let appVersion = AppVersion.current

    public init(store: RouterStore) {
        self.store = store
    }

    private var data: RouterData? { store.routerData }
    private var rsrp: Int? { data?.rsrpValue }
    private var sinr: Double? { data?.sinrValue }
    private var rsrpGrade: SignalGrade { SignalGrade.forRsrp(rsrp) }
    private var sinrGrade: SignalGrade { SignalGrade.forSinr(sinr) }

    private var rsrpPercentage: Double {
        MetricStats.rsrpPercentage(for: rsrp)
    }

    private var formattedTime: String {
        guard let date = store.lastUpdate else { return "--:--:--" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private var freshnessText: String {
        if store.isReconnectingAfterSettingsChange {
            return "Yeni router bağlanıyor..."
        }
        switch store.dataFreshness {
        case .live:
            return "Güncel · \(formattedTime)"
        case .paused:
            return "Duraklatıldı · \(formattedTime)"
        case .stale:
            return "Veri eski · \(formattedTime)"
        case .unavailable:
            return store.status.title
        }
    }

    private var freshnessColor: Color {
        if store.isReconnectingAfterSettingsChange {
            return .orange
        }
        switch store.dataFreshness {
        case .live:
            return .secondary
        case .paused:
            return .orange
        case .stale:
            return .red
        case .unavailable:
            if case .error = store.status {
                return Color(red: 0.96, green: 0.26, blue: 0.35)
            }
            return store.status == .connected ? .secondary : .orange
        }
    }

    private var freshnessDotColor: Color {
        if store.isReconnectingAfterSettingsChange {
            return .orange
        }
        switch store.dataFreshness {
        case .live:
            return .green
        case .paused:
            return .orange
        case .stale:
            return .red
        case .unavailable:
            if case .error = store.status {
                return Color(red: 0.96, green: 0.26, blue: 0.35)
            }
            return store.status == .connected ? .green : .orange
        }
    }

    private var disconnectedStateTitle: String {
        switch store.status {
        case .connecting:
            return "Router'a Bağlanılıyor..."
        case .loggingIn:
            return "Giriş Yapılıyor..."
        case .error:
            return "Bağlantı Hatası"
        case .offline, .connected:
            return store.isLoggedOut ? "Oturum Kapalı" : "Modem Bağlantısı Yok"
        }
    }

    private var disconnectedStateIcon: String {
        switch store.status {
        case .connecting, .loggingIn:
            return "arrow.triangle.2.circlepath"
        case .error:
            return "exclamationmark.triangle.fill"
        case .offline, .connected:
            return "antenna.radiowaves.left.and.right.slash"
        }
    }

    private var disconnectedStateColor: Color {
        switch store.status {
        case .connecting, .loggingIn:
            return .orange
        case .error:
            return Color(red: 0.96, green: 0.26, blue: 0.35)
        case .offline, .connected:
            return .secondary
        }
    }

    private var dataOpacity: Double {
        switch store.dataFreshness {
        case .stale, .paused:
            return 0.55
        case .live, .unavailable:
            return 1.0
        }
    }

    private var routerTitle: String {
        if let hw = data?.hardware_version, !hw.isEmpty {
            return "ZTE \(hw)"
        }
        return "Router Check"
    }

    public var body: some View {
        VStack(spacing: 12) {
            // Header
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(routerTitle)
                        .font(.headline)
                        .fontWeight(.bold)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(freshnessDotColor)
                            .frame(width: 6, height: 6)

                        Text(freshnessText)
                            .font(.caption2)
                            .foregroundColor(freshnessColor)
                    }
                }

                Spacer()

                Button {
                    Task {
                        await store.refresh()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .bold))
                        .rotationEffect(.degrees(store.isRefreshing ? 360 : 0))
                        .animation(store.isRefreshing ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: store.isRefreshing)
                }
                .buttonStyle(.plain)
                .padding(6)
                .background(Color.primary.opacity(0.06))
                .clipShape(Circle())
                .disabled(store.isRefreshing || store.isRecoveryOperationActive || store.isActionInFlight || store.isReconnectingAfterSettingsChange || store.isLoggedOut)
                .help(store.isLoggedOut ? "Yenilemek için önce giriş yapın" : "Anlık veriyi yenile")
                .accessibilityLabel("Anlık veriyi yenile")
                .accessibilityHint("Router telemetri verilerini hemen günceller.")
                .accessibilityIdentifier("popover.refresh")
            }

            // Recovery banner if active or finished
            if store.recoveryStep != .idle {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: recoveryBannerIcon)
                            .foregroundStyle(recoveryBannerColor)
                        Text(store.recoveryMessage.isEmpty ? "Hücre kurtarma işlemi devam ediyor..." : store.recoveryMessage)
                            .font(.caption2)
                            .foregroundStyle(.primary)
                            .lineLimit(store.recoveryStep == .cleanupFailed ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .help(store.recoveryMessage)
                    }
                    if store.recoveryStep == .cleanupFailed {
                        Button {
                            Task { await store.retryRecoveryCleanup() }
                        } label: {
                            Text(store.isRecoveryCleanupRetrying ? "Geri Yükleniyor..." : "Bağlantıyı Geri Yükle")
                                .font(.caption2)
                                .fontWeight(.medium)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(store.isRecoveryCleanupRetrying)
                        .accessibilityIdentifier("popover.recoveryRetry")
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(recoveryBannerColor.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            if let feedback = store.actionFeedback {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(
                            feedback.isError
                                ? Color(red: 0.96, green: 0.26, blue: 0.35)
                                : Color(red: 0.18, green: 0.84, blue: 0.45)
                        )
                    Text(feedback.message)
                        .font(.caption2)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button("Kapat") {
                        store.clearActionFeedback()
                    }
                    .font(.caption2)
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Bildirimi kapat")
                    .accessibilityIdentifier("popover.dismissFeedback")
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((feedback.isError ? Color.red : Color.green).opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            if store.status != .connected {
                VStack(spacing: 10) {
                    Image(systemName: disconnectedStateIcon)
                        .font(.system(size: 32))
                        .foregroundStyle(disconnectedStateColor)

                    Text(disconnectedStateTitle)
                        .font(.headline)

                    Text(store.errorMessage ?? store.status.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)

                    if let detail = store.technicalErrorDetail, !detail.isEmpty, case .error = store.status {
                        DisclosureGroup("Teknik Ayrıntılar", isExpanded: $isTechnicalErrorExpanded) {
                            HStack(alignment: .top, spacing: 6) {
                                Text(detail)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                                Spacer(minLength: 0)
                                Button("Kopyala") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(detail, forType: .string)
                                }
                                .font(.caption2)
                                .buttonStyle(.bordered)
                            }
                            .padding(.top, 4)
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(spacing: 8) {
                        Button(store.isLoggedOut ? "Giriş Yap" : "Tekrar Dene") {
                            Task {
                                if store.isLoggedOut {
                                    await store.login()
                                } else {
                                    await store.refresh()
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                        .disabled(store.isRefreshing || store.isRecoveryOperationActive || store.isActionInFlight || store.isReconnectingAfterSettingsChange)
                        .accessibilityIdentifier("popover.retry")

                        Button("Ayarlar") {
                            openSettingsInMainWindow()
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                        .disabled(store.isActionInFlight || store.pendingConfirmation != nil || store.isReconnectingAfterSettingsChange)
                        .accessibilityIdentifier("popover.settings")

                        Button("Ana Pencere") {
                            openMainWindow()
                        }
                        .buttonStyle(.borderedProminent)
                        .font(.caption)
                        .accessibilityIdentifier("popover.openMainWindow")
                    }
                }
                .padding(.vertical, 16)
            } else {
                // Top Signal Bar (Mirrors BatterySOCView in Deye)
                VStack(spacing: 8) {
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(rsrpGrade.color)

                            Text("Sinyal Gücü (RSRP)")
                                .font(.subheadline)
                                .fontWeight(.medium)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        HStack(spacing: 6) {
                            Text(rsrpGrade.rawValue)
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(rsrpGrade.color)

                            Text(rsrp.map { "\($0) dBm" } ?? "--")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                        }
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))

                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [rsrpGrade.color.opacity(0.8), rsrpGrade.color],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(0, min(geo.size.width, geo.size.width * CGFloat(rsrpPercentage))))
                                .shadow(color: rsrpGrade.color.opacity(0.3), radius: 3, x: 0, y: 0)
                        }
                    }
                    .frame(height: 7)
                }
                .padding(12)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                        }
                }
                .opacity(dataOpacity)

                // 2x2 Grid for Key Metrics (Mirrors EnergyCard grid in Deye)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    let dl = data?.dlSpeedBps
                    let ul = data?.ulSpeedBps
                    let dlMax = store.dlHistory.max()
                    let ulMax = store.ulHistory.max()

                    MetricCard(
                        title: "İndirme",
                        icon: "arrow.down.circle.fill",
                        valueText: Formatters.formatSpeed(bps: dl),
                        subtitle: dlMax.flatMap { $0 > 0 ? "Pik: \(Formatters.formatSpeed(bps: $0))" : nil } ?? "Aktif Hız",
                        tintColor: .cyan
                    )

                    MetricCard(
                        title: "Yükleme",
                        icon: "arrow.up.circle.fill",
                        valueText: Formatters.formatSpeed(bps: ul),
                        subtitle: ulMax.flatMap { $0 > 0 ? "Pik: \(Formatters.formatSpeed(bps: $0))" : nil } ?? "Aktif Hız",
                        tintColor: .purple
                    )

                    MetricCard(
                        title: "SNR (Kalite)",
                        icon: "bolt.fill",
                        valueText: sinr.map { String(format: "%.1f dB", $0) } ?? "--",
                        subtitle: sinrGrade.rawValue,
                        tintColor: sinrGrade.color
                    )

                    let cell = Formatters.displayText(data?.cell_id)
                    let earfcn = data?.Z_dl_earfcn?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let net = Formatters.networkTypeLabel(data?.network_type)

                    MetricCard(
                        title: "Hücre (Cell ID)",
                        icon: "mappin.circle.fill",
                        valueText: cell,
                        subtitle: !earfcn.isEmpty ? "EARFCN: \(earfcn) · \(net)" : net,
                        tintColor: .red
                    )
                }
                .opacity(dataOpacity)
            }

            Divider()

            // Footer Actions
            HStack {
                Button("Ana Pencere") {
                    openMainWindow()
                }
                .buttonStyle(.link)
                .font(.caption)
                .accessibilityIdentifier("popover.footerMainWindow")

                Text("·").foregroundStyle(.secondary)

                Button(store.isRecovering ? "Kurtarılıyor..." : "⚡ Hücreyi Kurtar") {
                    store.requestStartCellRecovery(source: .popover)
                }
                .buttonStyle(.link)
                .font(.caption)
                .disabled(!store.canStartRecovery || store.isActionInFlight || store.pendingConfirmation != nil || store.isReconnectingAfterSettingsChange)
                .accessibilityIdentifier("popover.footerRecovery")

                Spacer()

                Text(appVersion.compactDisplay)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .textSelection(.enabled)
                    .accessibilityLabel("Uygulama sürümü \(appVersion.compactDisplay)")
                    .accessibilityIdentifier("popover.version")

                Button("Çıkış") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.link)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Uygulamadan çıkış")
                .accessibilityIdentifier("popover.quit")
            }
        }
        .padding(14)
        .frame(width: 360)
        .preferredColorScheme(store.colorScheme)
        .alert(
            store.pendingConfirmation?.action.title ?? "",
            isPresented: Binding(
                get: { store.pendingConfirmation?.source == .popover },
                set: { isPresented in
                    if !isPresented {
                        store.cancelPendingConfirmation()
                    }
                }
            )
        ) {
            Button(store.pendingConfirmation?.action.confirmButtonTitle ?? "Onayla", role: .destructive) {
                guard let pending = store.pendingConfirmation else { return }
                Task { await store.performConfirmedAction(pending) }
            }
            Button("Vazgeç", role: .cancel) {
                store.cancelPendingConfirmation()
            }
        } message: {
            Text(store.pendingConfirmation?.action.message ?? "")
        }
    }

    private var recoveryBannerColor: Color {
        switch store.recoveryStep {
        case .cleanupFailed, .failed:
            return Color(red: 0.96, green: 0.26, blue: 0.35)
        case .completed:
            return Color(red: 0.18, green: 0.84, blue: 0.45)
        default:
            return .yellow
        }
    }

    private var recoveryBannerIcon: String {
        switch store.recoveryStep {
        case .cleanupFailed, .failed:
            return "exclamationmark.triangle.fill"
        case .completed:
            return "checkmark.circle.fill"
        default:
            return "bolt.fill"
        }
    }

    private func openMainWindow() {
        if WindowManager.shared.mainWindow == nil {
            openWindow(id: "main")
        }
        WindowManager.shared.showMainWindow()
    }

    private func openSettingsInMainWindow() {
        openMainWindow()
        guard !store.isActionInFlight,
              store.pendingConfirmation == nil,
              !store.isReconnectingAfterSettingsChange else { return }
        store.isSettingsPresented = true
    }
}

private struct MetricCard: View {
    let title: String
    let icon: String
    let valueText: String
    let subtitle: String?
    let tintColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tintColor)
                    .frame(width: 28, height: 28)
                    .background(tintColor.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                Text(title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)

                Spacer()
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(valueText)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                if let subtitle = subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .fontWeight(.medium)
                        .foregroundStyle(tintColor)
                        .lineLimit(1)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                }
        }
    }
}
