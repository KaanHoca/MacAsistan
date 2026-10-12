import SwiftUI
import UserNotifications
import LocalAuthentication

@main
struct MobilApp: App {
    @UIApplicationDelegateAdaptor(MobilDelegate.self) var delegate
    @StateObject private var baglanti = Baglanti.shared
    @StateObject private var kilit = Kilit()
    @Environment(\.scenePhase) private var faz

    var body: some Scene {
        WindowGroup {
            KokView()
                .environmentObject(baglanti)
                .environmentObject(kilit)
        }
        .onChange(of: faz) { _, f in
            switch f {
            case .active:
                kilit.ac()
                baglanti.baglan()
            case .background:
                kilit.kilitle()
                baglanti.kes()
            default: break
            }
        }
    }
}

/// Uygulama her öne gelişte Face ID / parola ister (telefondan Mac'e erişim var)
@MainActor
final class Kilit: ObservableObject {
    @Published private(set) var kilitli = true
    private var soruluyor = false

    func kilitle() { kilitli = true }

    func ac() {
        guard kilitli, !soruluyor else { return }
        #if DEBUG
        // Simülatörde ekran görüntüsü testleri için
        if ProcessInfo.processInfo.environment["MACASISTAN_KILITSIZ"] == "1" {
            kilitli = false
            return
        }
        #endif
        let c = LAContext()
        var hata: NSError?
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: &hata) else {
            kilitli = false
            MobilDelegate.bildirimeKaydol()
            return
        }
        soruluyor = true
        c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Mac'ine erişmek için kimliğini doğrula") { tamam, _ in
            Task { @MainActor in
                self.soruluyor = false
                if tamam {
                    self.kilitli = false
                    MobilDelegate.bildirimeKaydol()
                }
            }
        }
    }
}

final class MobilDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let merkez = UNUserNotificationCenter.current()
        merkez.delegate = self
        // Mac'teki izin bildirimiyle aynı kategori: kilit ekranından Evet / Hayır
        merkez.setNotificationCategories([
            UNNotificationCategory(identifier: "terminal-izin", actions: [
                UNNotificationAction(identifier: "izin-evet", title: "Evet, izin ver", options: [.authenticationRequired]),
                UNNotificationAction(identifier: "izin-hayir", title: "Hayır", options: [.destructive, .authenticationRequired]),
            ], intentIdentifiers: []),
        ])
        return true
    }

    /// Face ID kilidi açıldıktan sonra: izin penceresi Face ID penceresiyle üst üste binmesin.
    /// İzin bir kez sorulur; sonraki açılışlarda yalnız cihaz adresini (token) yeniler.
    static func bildirimeKaydol() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { izin, _ in
            guard izin else { return }
            DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in Baglanti.shared.apnsTokenAyarla(hex) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in Baglanti.shared.uyari = "Bildirim kaydı başarısız: \(error.localizedDescription)" }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let bilgi = response.notification.request.content.userInfo
        let eylem = response.actionIdentifier
        guard eylem == "izin-evet" || eylem == "izin-hayir",
              let soru = (bilgi["terminalSorusu"] as? String).flatMap(UUID.init(uuidString:)) else {
            completionHandler(); return
        }
        Task {
            let hata = await Baglanti.tekSeferlik(UzakIstek(tip: .soruCevap, soruId: soru, secimNo: eylem == "izin-evet" ? "1" : nil))
            if let hata {
                // Sonucu sessizce yutma: gönderilemediyse kullanıcıya söyle
                let icerik = UNMutableNotificationContent()
                icerik.title = "Cevap Mac'e iletilemedi"
                icerik.body = hata
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: icerik, trigger: nil))
            }
            completionHandler()
        }
    }
}
