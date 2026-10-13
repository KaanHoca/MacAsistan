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
        .commands { MacAsistanKomutlari() }
    }
}

/// Ana menü: sekmeler (⌘1…), terminal işleri, ayarlar
struct MacAsistanKomutlari: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Ayarlar…") { AnaPencere.goster(.ben) }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("Yeni Terminal") { TerminalYonetici.shared.yeniKabukSecilideki() }.keyboardShortcut("t")
            Button("Hızlı Sor") { HizliPanel.goster() }.keyboardShortcut("k")
        }
        CommandMenu("Sekmeler") {
            ForEach(Array(Sekme.allCases.enumerated()), id: \.element) { i, s in
                Button(s.rawValue) { AnaPencere.goster(s) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
        }
        CommandMenu("Terminal") {
            Button("Yeni Terminal") { TerminalYonetici.shared.yeniKabukSecilideki() }
            Button("Seçili Terminali Kapat") { TerminalYonetici.shared.kapatSecili() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
            Button("Bitenleri Temizle") { TerminalYonetici.shared.bitenleriTemizle() }
            Divider()
            Button("Tüm Terminalleri Kapat…") { AnaPencere.tumTerminalleriKapatSor() }
        }
        CommandGroup(before: .windowList) {
            Button("MacAsistan Ana Penceresi") { AnaPencere.goster() }.keyboardShortcut("0")
            Divider()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        // Kapanmış bir alt sürecin borusuna yazmak uygulamayı öldürmesin; yazma hata döndürsün
        signal(SIGPIPE, SIG_IGN)
        // Girişte (login item) sessizce başla; kullanıcı açtıysa pencereyi göster
        let girisOgesi = NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        Task { @MainActor in
            AppState.shared.baslat()
            TerminalYonetici.shared.geriYukle()
            if Telefon.shared.eslendi { UzakSunucu.shared.baslat(); Telefon.shared.tailscaleYenile() }
            CanliKart.shared.baslat()
            GeceAjani.shared.hazirla()
            AppState.shared.cokmeBildir(CokmeBekcisi.kontrol())
            if !girisOgesi { AnaPencere.goster() }
        }
    }

    /// Dock simgesine tıklanınca pencere yoksa aç
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainActor.assumeIsolated { AnaPencere.goster() } }
        return true
    }

    /// Pencere kapansa da asistan arka planda (menü çubuğunda) çalışmaya devam eder
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Açık terminal varken çıkışta sor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { AnaPencere.cikisOnayi() }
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
        case "kabuk":   // macasistan://kabuk/Earmonia (proje yoksa Projeler klasörü)
            let p = url.pathComponents.dropFirst().first
            Task { @MainActor in TerminalYonetici.shared.yeniKabuk(proje: p) }; return
        case "toparla": Task { @MainActor in await AppState.shared.hafizayiToparla() }; return
        default: break
        }
        let sekme: Sekme = switch url.host ?? "" {
        case "sohbet": .sohbet
        case "terminal": .terminal
        case "sorular": .kartlar
        case "gorevler": .gorevler
        case "ben": .ben
        case "gece": .gece
        default: .simdi
        }
        Task { @MainActor in AnaPencere.goster(sekme) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let bilgi = response.notification.request.content.userInfo
        let ham = bilgi["sekme"] as? String
        let terminal = bilgi["terminal"] as? String
        let soru = (bilgi["terminalSorusu"] as? String).flatMap(UUID.init(uuidString:))
        let eylem = response.actionIdentifier
        Task { @MainActor in
            if let soru, eylem == "izin-evet" || eylem == "izin-hayir" {
                // Uygulamayı öne getirmeden terminale cevabı yaz
                let s = AppState.shared.sohbet.last { $0.terminalSorusu?.id == soru }?.terminalSorusu
                AppState.shared.terminalSorusunuCevapla(soru, secim: eylem == "izin-evet" ? s?.secenekler.first : nil)
            } else if let terminal {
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

/// Elle yönetilen ana pencere (terminal görünümleri pencere kapanıp açılsa da yaşasın diye tek ve kalıcı).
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

    static func cikisOnayi() -> NSApplication.TerminateReply {
        let t = TerminalYonetici.shared
        guard t.acikSayisi > 0 else { return .terminateNow }
        let a = NSAlert()
        a.messageText = "\(t.acikSayisi) terminal açık"
        if Tmux.kurulu {
            a.informativeText = "Çıkarsan arka planda çalışmaya devam ederler; MacAsistan'ı yeniden açınca kaldıkları yerden sürer."
            a.addButton(withTitle: "Çık")
            a.addButton(withTitle: "Terminalleri Kapatıp Çık")
        } else {
            a.informativeText = "Çıkarsan içlerinde çalışan her şey kapanır."
            a.addButton(withTitle: "Kapatıp Çık")
        }
        a.addButton(withTitle: "Vazgeç")
        NSApp.activate(ignoringOtherApps: true)
        let cevap = a.runModal()
        switch (Tmux.kurulu, cevap) {
        case (true, .alertFirstButtonReturn): return .terminateNow
        case (true, .alertSecondButtonReturn), (false, .alertFirstButtonReturn):
            t.hepsiniKapat(); return .terminateNow
        default: return .terminateCancel
        }
    }

    static func tumTerminalleriKapatSor() {
        let t = TerminalYonetici.shared
        guard !t.oturumlar.isEmpty else { return }
        let a = NSAlert()
        a.messageText = "Tüm terminaller kapatılsın mı?"
        a.informativeText = "İçlerinde çalışan Claude Code işleri ve komutlar sonlandırılır."
        a.addButton(withTitle: "Hepsini Kapat").hasDestructiveAction = true
        a.addButton(withTitle: "Vazgeç")
        if a.runModal() == .alertFirstButtonReturn { t.hepsiniKapat() }
    }
}
