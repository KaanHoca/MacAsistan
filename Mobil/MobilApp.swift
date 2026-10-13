import SwiftUI
import UserNotifications
import LocalAuthentication
import ActivityKit

@main
struct MobilApp: App {
    @UIApplicationDelegateAdaptor(MobilDelegate.self) var delegate
    @StateObject private var baglanti = Baglanti.shared
    @StateObject private var kilit = Kilit()
    @Environment(\.scenePhase) private var faz

    init() {
        // Canlı karttaki Evet / Hayır (uygulama kapalıysa iOS onu arka planda başlatır)
        IzinCevaplayici.cevapla = { soru, evet in
            guard let id = UUID(uuidString: soru) else { return "Geçersiz soru" }
            return await Baglanti.tekSeferlik(UzakIstek(tip: .soruCevap, soruId: id, secimNo: evet ? "1" : nil))
        }
        CanliKartAdresleri.izle()
        #if DEBUG
        // Simülatörde canlı kartın görünümünü denemek için örnek kart
        if ProcessInfo.processInfo.environment["MACASISTAN_LA_DENEME"] == "1" {
            typealias Is = ClaudeAktiviteAttributes.Is
            let b = Date.now.addingTimeInterval(-754).timeIntervalSince1970
            let d = ClaudeAktiviteAttributes.ContentState(isler: [
                Is(id: "a1", ad: "Akoria", durum: Is.izin, istek: "Giriş ekranını yeniden düzenle", baslangic: b,
                   soruId: "00000000-0000-0000-0000-000000000001", ayrinti: "npm install @supabase/supabase-js"),
                Is(id: "a2", ad: "Earmonia", durum: Is.calisiyor, istek: "TestFlight için sürümü 1.0 (2) yap", baslangic: b),
                Is(id: "a3", ad: "MacAsistan", durum: Is.sirasende, istek: "README'yi özetle", baslangic: b),
            ], guncellendi: Date.now.timeIntervalSince1970)
            _ = try? Activity.request(attributes: ClaudeAktiviteAttributes(macAdi: "Recep MacBook Air"),
                                      content: .init(state: d, staleDate: nil))
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            KokView()
                .environmentObject(baglanti)
                .environmentObject(kilit)
                .onOpenURL { url in
                    // macasistanmobil://terminal/<id>
                    if url.host == "terminal" {
                        let id = url.lastPathComponent
                        baglanti.acilacakTerminal = id.isEmpty || id == "/" ? "" : id
                    }
                }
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
            if bilgi["sekme"] as? String == "Gece" {
                Task { @MainActor in
                    Baglanti.shared.sekmeIstegi = .simdi
                    Baglanti.shared.geceAcilsin = true
                }
            }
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

/// Canlı kartın push adreslerini (başlatma ve güncelleme) Mac'e bildirir. Mac kartı bu adreslerle
/// başlatır, günceller ve bitirir; uygulamanın açık olması gerekmez.
enum CanliKartAdresleri {
    private static var izleniyor = false

    @MainActor static func izle() {
        guard !izleniyor else { return }
        izleniyor = true
        // Push ile başlatma adresi (iOS 17.2+)
        if #available(iOS 17.2, *) {
            Task {
                for await veri in Activity<ClaudeAktiviteAttributes>.pushToStartTokenUpdates {
                    await bildir(UzakIstek(tip: .apnsKaydet, cihaz: UIDevice.current.name, laBaslatToken: hex(veri)))
                }
            }
        }
        // Açık ve yeni başlayan kartların güncelleme adresleri
        for a in Activity<ClaudeAktiviteAttributes>.activities { kartIzle(a) }
        Task {
            for await a in Activity<ClaudeAktiviteAttributes>.activityUpdates { kartIzle(a) }
        }
    }

    private static func kartIzle(_ a: Activity<ClaudeAktiviteAttributes>) {
        Task {
            for await veri in a.pushTokenUpdates {
                await bildir(UzakIstek(tip: .apnsKaydet, cihaz: UIDevice.current.name, laToken: hex(veri)))
            }
        }
        Task {
            for await durum in a.activityStateUpdates where durum == .dismissed || durum == .ended {
                await bildir(UzakIstek(tip: .apnsKaydet, cihaz: UIDevice.current.name, laToken: ""))
            }
        }
    }

    private static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

    /// Uygulama arka planda uyandırılmış olabilir: ayrı, tek seferlik bağlantıyla gönder
    private static func bildir(_ i: UzakIstek) async {
        _ = await Baglanti.tekSeferlik(i)
    }
}
