import SwiftUI
import AppKit

public struct DashboardView: View {
    @Bindable public var store: RouterStore
    @State private var isTechnicalErrorExpanded = false

    public init(store: RouterStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            HeaderView(store: store)

            Divider()

            if let configError = store.configErrorMessage {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(configError)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button("Ayarları Aç") {
                        store.isSettingsPresented = true
                    }
                    .font(.caption2)
                    .buttonStyle(.bordered)
                    Button("Kapat") {
                        store.clearConfigError()
                    }
                    .font(.caption2)
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.12))
            }

            if let feedback = store.actionFeedback {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundColor(
                            feedback.isError
                                ? Color(red: 0.96, green: 0.26, blue: 0.35)
                                : Color(red: 0.18, green: 0.84, blue: 0.45)
                        )
                    Text(feedback.message)
                        .font(.caption)
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button("Kapat") {
                        store.clearActionFeedback()
                    }
                    .font(.caption2)
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background((feedback.isError ? Color.red : Color.green).opacity(0.12))
            }

            if store.status == .offline && store.routerData == nil && store.errorMessage == nil && !store.isLoggedOut {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundColor(.blue)
                    Text("Başlamak için Ayarlar (Cmd+,) bölümünden router adresini ve şifresini kontrol edin.")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Ayarları Aç") {
                        store.isSettingsPresented = true
                    }
                    .font(.caption2)
                    .buttonStyle(.bordered)
                    .disabled(store.isActionInFlight || store.pendingConfirmation != nil || store.isReconnectingAfterSettingsChange)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.blue.opacity(0.10))
            }

            if let error = store.errorMessage, store.status != .connected {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(Color(red: 0.96, green: 0.26, blue: 0.35))
                        Text(error)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                        Button("Ayarları Aç") {
                            store.isSettingsPresented = true
                        }
                        .font(.caption2)
                        .buttonStyle(.bordered)
                        .disabled(store.isActionInFlight || store.pendingConfirmation != nil || store.isReconnectingAfterSettingsChange)
                        Button(store.isLoggedOut ? "Giriş Yap" : "Tekrar Dene") {
                            Task {
                                if store.isLoggedOut {
                                    await store.login()
                                } else {
                                    await store.refresh()
                                }
                            }
                        }
                        .font(.caption2)
                        .buttonStyle(.bordered)
                    }

                    if let detail = store.technicalErrorDetail, !detail.isEmpty {
                        DisclosureGroup("Teknik Ayrıntılar", isExpanded: $isTechnicalErrorExpanded) {
                            HStack(alignment: .top, spacing: 8) {
                                Text(detail)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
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
                        .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.12))
            }

            if store.recoveryStep != .idle {
                CellRecoveryBannerView(store: store)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    // Top Row: Signal & Speeds
                    HStack(alignment: .top, spacing: 16) {
                        SignalCardView(store: store)
                        SpeedCardView(store: store)
                    }

                    // Bottom Row: Network & System
                    HStack(alignment: .top, spacing: 16) {
                        NetworkInfoCardView(store: store)
                        SystemInfoCardView(store: store)
                    }
                }
                .padding(16)
                .opacity(store.dataFreshness == .stale || store.dataFreshness == .paused ? 0.55 : 1.0)
                .animation(.easeInOut(duration: 0.2), value: store.dataFreshness)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(minWidth: 860, idealWidth: 880, minHeight: 580, idealHeight: 585)
        .background(Color(nsColor: .windowBackgroundColor))
        .background(
            WindowAccessor { window in
                WindowManager.shared.register(window: window, store: store)
            }
        )
        .preferredColorScheme(store.colorScheme)
        .animation(.easeInOut(duration: 0.25), value: store.recoveryStep)
        .sheet(isPresented: $store.isSettingsPresented) {
            SettingsSheetView(store: store)
        }
        .alert(
            store.pendingConfirmation?.action.title ?? "",
            isPresented: Binding(
                get: { store.pendingConfirmation?.source == .mainWindow },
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
}
