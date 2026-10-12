import SwiftUI
import UserNotifications

@main
struct MacAsistanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var state = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView().environmentObject(state)
        } label: {
            Image(systemName: state.duraklatildi ? "pause.circle"
                  : state.bekleyenKartlar.isEmpty ? "sparkles" : "sparkles.rectangle.stack.fill")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Task { @MainActor in AppState.shared.baslat() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppState.shared.kapat() }
    }

    /// Widget butonları: macasistan://sohbet, macasistan://sorular, macasistan://simdi …
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        switch url.host {
        case "dusun": Task { @MainActor in await AppState.shared.dusun() }; return
        case "brifing": Task { @MainActor in await AppState.shared.gunBrifingi() }; return
        case "bekci": Task { @MainActor in await AppState.shared.bekciTara() }; return
        case "donus":   // macasistan://donus/Earmonia
            let p = url.lastPathComponent
            Task { @MainActor in AppState.shared.projeDonusKontrol(p, zorla: true) }; return
        case "sor": Task { @MainActor in HizliPanel.goster() }; return
        case "toparla": Task { @MainActor in await AppState.shared.hafizayiToparla() }; return
        default: break
        }
        let sekme: Sekme = switch url.host ?? "" {
        case "sohbet": .sohbet
        case "terminal": .terminal
        case "sorular": .kartlar
        case "gorevler": .gorevler
        case "ben": .ben
        default: .simdi
        }
        Task { @MainActor in AnaPencere.goster(sekme) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let bilgi = response.notification.request.content.userInfo
        let ham = bilgi["sekme"] as? String
        let terminal = bilgi["terminal"] as? String
        Task { @MainActor in
            if let terminal {
                TerminalYonetici.shared.secili = terminal
                TerminalYonetici.shared.goster()
            } else {
                AnaPencere.goster(Sekme(rawValue: ham ?? "") ?? .kartlar)
            }
        }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

/// Menü çubuğu uygulamasında elle yönetilen ana pencere.
@MainActor
enum AnaPencere {
    private static var pencere: NSWindow?

    /// Ana pencere şu an önde ve etkin mi
    static var onde: Bool { NSApp.isActive && pencere?.isKeyWindow == true }

    static func goster(_ sekme: Sekme? = nil) {
        if let sekme { AppState.shared.sekme = sekme }
        if pencere == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "MacAsistan"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 620, height: 440)
            w.contentView = NSHostingView(rootView: MainView().environmentObject(AppState.shared))
            w.center()
            w.setFrameAutosaveName("MacAsistanAnaPencere")
            pencere = w
        }
        NSApp.activate(ignoringOtherApps: true)
        pencere?.makeKeyAndOrderFront(nil)
    }
}
