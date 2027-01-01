import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowManager.shared.showMainWindow()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: WindowManager.shared.store?.isRecoveryOperationActive == true) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Hücre Kurtarma devam ediyor"
            alert.informativeText = "Yönlendirici yarım kalmış bir ağ yapılandırmasında kalmasın diye işlem sürerken uygulamadan çıkılamaz. Lütfen işlemin tamamlanmasını bekleyin; hücre kurtarma sürüyorsa önce iptal edin."
            alert.addButton(withTitle: "Tamam")
            alert.runModal()
            return .terminateCancel
        }
        WindowManager.shared.isTerminating = true
        return .terminateNow
    }
}

@main
struct RouterCheckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var store = RouterStore()

    private var menuBarLabel: String {
        if store.isRecovering {
            return "⚡ Kurtarılıyor..."
        }
        guard store.status == .connected, let data = store.routerData else {
            switch store.status {
            case .connecting, .loggingIn:
                return "🟡 Bağlanıyor..."
            case .error:
                return "🔴 Hata"
            case .offline, .connected:
                return "🔴 Çevrimdışı"
            }
        }
        return Formatters.menuBarStatusLabel(
            networkType: data.network_type,
            sinr: data.sinrValue,
            cellId: data.cell_id
        )
    }

    var body: some Scene {
        Window("Router Check", id: "main") {
            DashboardView(store: store)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 880, height: 585)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("Router Check Hakkında") {
                    let appVersion = AppVersion.current
                    var options: [NSApplication.AboutPanelOptionKey: Any] = [
                        NSApplication.AboutPanelOptionKey.applicationName: "Router Check",
                        NSApplication.AboutPanelOptionKey.applicationVersion: appVersion.version
                    ]
                    if let buildLabel = appVersion.aboutBuildLabel {
                        options[NSApplication.AboutPanelOptionKey.version] = buildLabel
                    }
                    NSApplication.shared.orderFrontStandardAboutPanel(options: options)
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Ayarlar...") {
                    WindowManager.shared.showMainWindow()
                    if !store.isActionInFlight && store.pendingConfirmation == nil && !store.isReconnectingAfterSettingsChange {
                        store.isSettingsPresented = true
                    }
                }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(store.isActionInFlight || store.pendingConfirmation != nil || store.isReconnectingAfterSettingsChange)
            }
        }

        MenuBarExtra {
            MenuBarPopoverView(store: store)
        } label: {
            Text(menuBarLabel)
        }
        .menuBarExtraStyle(.window)
    }
}
