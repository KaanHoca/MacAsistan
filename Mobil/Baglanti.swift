import Foundation
import UIKit
import Security
import UserNotifications

/// Mac'teki MacAsistan'a Tailscale üzerinden WebSocket bağlantısı.
@MainActor
final class Baglanti: ObservableObject {
    static let shared = Baglanti()

    enum Durum: Equatable { case eslenmedi, baglaniyor, bagli, kopuk(String) }

    @Published private(set) var durum: Durum = .eslenmedi
    @Published private(set) var veri: UzakDurum?
    @Published private(set) var esleme: EslemeBilgisi?
    @Published var uyari: String?
    /// Mac'ten en son mesaj alınan an (bağlantı koptuğunda "en son ne zaman görüldü")
    @Published private(set) var sonGorulme: Date? = UserDefaults.standard.object(forKey: "sonGorulme") as? Date
    /// Cevabı alınamadığı için bağlantı gelince aynı kimlikle yeniden gönderilecek istekler
    @Published private(set) var gidenler: [UzakIstek] = []
    private var gidenZamani: [String: Date] = [:]
    private var gidenlerGonderiliyor = false
    private var yoklama: Task<Void, Never>?
    /// Canlı karta ya da bildirime dokununca açılacak terminal
    @Published var acilacakTerminal: String?
    /// Şimdi panelindeki kutucuklardan sekmeye geçiş
    @Published var sekmeIstegi: MobilSekme?
    /// "Gece raporu hazır" bildirimine dokununca Gece Ajanı ekranı açılır
    @Published var geceAcilsin = false
    /// Canlı terminal alıcıları (terminalId → baytlar / yayın bitti)
    private var canliAlicilar: [String: (ArraySlice<UInt8>) -> Void] = [:]
    private var canliBitisleri: [String: () -> Void] = [:]

    private var gorev: URLSessionWebSocketTask?
    private var apnsToken: String?
    /// Cevabı beklenen istekler (istekId → devam)
    private var bekleyenler: [String: CheckedContinuation<UzakYanit?, Never>] = [:]
    private var aktif = false
    private var deneme = 0

    private init() {
        #if DEBUG
        // Simülatörde QR taranamaz: test için eşleme ortam değişkeniyle verilebilir
        if let j = ProcessInfo.processInfo.environment["MACASISTAN_ESLEME"],
           let b = try? JSONDecoder().decode(EslemeBilgisi.self, from: Data(j.utf8)) {
            Anahtarlik.yaz(b)
        }
        #endif
        esleme = Anahtarlik.oku()
        if esleme != nil { durum = .kopuk("Bağlanılmadı") }
    }

    // MARK: Eşleme

    func esle(_ b: EslemeBilgisi) {
        Anahtarlik.yaz(b)
        esleme = b
        kes()
        baglan()
    }

    func eslemeyiSil() {
        kes()
        Anahtarlik.sil()
        esleme = nil
        veri = nil
        durum = .eslenmedi
    }

    // MARK: Bağlantı

    private static func url(_ b: EslemeBilgisi) -> URL? { URL(string: "ws://\(b.host):\(b.port)") }

    func baglan() {
        aktif = true
        guard let b = esleme, gorev == nil, let url = Self.url(b) else { return }
        durum = .baglaniyor
        let g = URLSession.shared.webSocketTask(with: url)
        gorev = g
        g.resume()
        gonder(UzakIstek(tip: .merhaba, token: b.token, cihaz: UIDevice.current.name))
        if let apnsToken { gonder(Self.apnsIstegi(apnsToken)) }
        dinle(g)
        // Kopan bağlantıyı WebSocket kendiliğinden fark etmez: 20 sn'de bir yokla
        yoklama?.cancel()
        yoklama = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let self, self.gorev === g else { return }
                g.sendPing { hata in
                    guard hata != nil else { return }
                    Task { @MainActor in
                        guard self.gorev === g else { return }
                        g.cancel()
                        self.gorev = nil
                        self.bekleyenleriBosalt()
                        self.durum = .kopuk("Mac'le bağlantı koptu")
                        self.yenidenDene()
                    }
                }
            }
        }
    }

    func kes() {
        aktif = false
        yoklama?.cancel()
        gorev?.cancel(with: .goingAway, reason: nil)
        gorev = nil
        bekleyenleriBosalt()
        if esleme != nil { durum = .kopuk("Bağlantı kapalı") }
    }

    private func dinle(_ g: URLSessionWebSocketTask) {
        g.receive { [weak self] sonuc in
            Task { @MainActor in
                guard let self, self.gorev === g else { return }
                switch sonuc {
                case .success(let m):
                    switch m {
                    case .string(let s): self.isle(Data(s.utf8))
                    case .data(let d): self.canliIsle(d)
                    @unknown default: break
                    }
                    self.dinle(g)
                case .failure(let e):
                    self.gorev = nil
                    self.bekleyenleriBosalt()
                    self.durum = .kopuk(Self.anlasilir(e))
                    self.yenidenDene()
                }
            }
        }
    }

    private func yenidenDene() {
        guard aktif else { return }
        deneme += 1
        let bekle = min(pow(2, Double(min(deneme, 5))), 30)
        DispatchQueue.main.asyncAfter(deadline: .now() + bekle) { [weak self] in
            guard let self, self.aktif, self.gorev == nil else { return }
            self.baglan()
        }
    }

    private func isle(_ d: Data) {
        guard let y = try? JSONDecoder().decode(UzakYanit.self, from: d) else { return }
        sonGorulme = .now
        UserDefaults.standard.set(sonGorulme, forKey: "sonGorulme")
        if y.tip == .durum, let v = y.durum {
            if veri?.gorevler != v.gorevler || veri?.bugun != v.bugun {
                HatirlatmaPlani.guncelle(v.gorevler, bugun: v.bugun)
            }
            veri = v
            let yeniBaglandi = durum != .bagli
            durum = .bagli
            deneme = 0
            if yeniBaglandi { Task { await gidenleriGonder() } }
        }
        // Beklenen bir isteğin cevabıysa ona ilet; değilse hata kullanıcıya gösterilir
        if let id = y.istekId, let devam = bekleyenler.removeValue(forKey: id) {
            devam.resume(returning: y)
            return
        }
        if y.tip == .canliBitti, let id = y.metin {
            canliBitisleri[id]?()
            return
        }
        if y.tip == .hata {
            uyari = y.mesaj
            if y.mesaj?.contains("Eşleme geçersiz") == true { aktif = false }
        }
    }

    // MARK: Canlı terminal

    func canliDinle(_ terminalId: String, veri: @escaping (ArraySlice<UInt8>) -> Void, bitti: @escaping () -> Void) {
        canliAlicilar[terminalId] = veri
        canliBitisleri[terminalId] = bitti
    }

    func canliBirak(_ terminalId: String) {
        canliAlicilar[terminalId] = nil
        canliBitisleri[terminalId] = nil
        if durum == .bagli { gonder(UzakIstek(tip: .canliBitir, terminalId: terminalId)) }
    }

    /// Telefon klavyesinden gelen baytlar
    func canliYaz(_ terminalId: String, _ baytlar: ArraySlice<UInt8>) {
        gorev?.send(.data(CanliCerceve.paketle(terminalId, baytlar))) { _ in }
    }

    private func canliIsle(_ d: Data) {
        sonGorulme = .now
        guard let (id, baytlar) = CanliCerceve.ac(d) else { return }
        canliAlicilar[id]?(baytlar)
    }

    private func bekleyenleriBosalt() {
        let liste = bekleyenler
        bekleyenler = [:]
        for d in liste.values { d.resume(returning: nil) }
    }

    private static func anlasilir(_ e: Error) -> String {
        let ns = e as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorTimedOut, NSURLErrorCannotConnectToHost:
                return "Mac'e ulaşılamıyor. Tailscale iki cihazda da açık mı, Mac uyanık mı?"
            case NSURLErrorNotConnectedToInternet: return "İnternet bağlantısı yok"
            default: break
            }
        }
        return e.localizedDescription
    }

    // MARK: İstekler

    private func gonder(_ i: UzakIstek) {
        guard let g = gorev, let veri = try? JSONEncoder().encode(i), let s = String(data: veri, encoding: .utf8) else { return }
        g.send(.string(s)) { _ in }
    }

    /// Eylem isteği. Mac'ten cevap gelmezse (bağlantı koptu, zaman aşımı) bağlantı kurulunca aynı kimlikle
    /// yeniden gönderilir; Mac aynı kimliği ikinci kez yürütmez. `tekrarla: false` olanlar (terminale tuş/yazı)
    /// geç gidince zarar verebileceği için yeniden denenmez, kullanıcıya söylenir.
    func yap(_ i: UzakIstek, tekrarla: Bool = true) {
        var i = i
        let id = UUID().uuidString
        i.istekId = id
        Task { await garantili(i, tekrarla: tekrarla) }
    }

    private func garantili(_ i: UzakIstek, tekrarla: Bool) async {
        guard let id = i.istekId else { return }
        if let y = await kimlikleSor(i) {
            gidenler.removeAll { $0.istekId == id }
            gidenZamani[id] = nil
            if y.tip == .hata { uyari = y.mesaj }
            return
        }
        if tekrarla {
            if !gidenler.contains(where: { $0.istekId == id }) {
                gidenler.append(i)
                gidenZamani[id] = .now
            }
        } else {
            uyari = "Gönderilemedi: Mac'e ulaşılamıyor. Bağlantı gelince tekrar dene."
        }
    }

    /// Bekleyenleri sırayla yeniden gönderir; 10 dakikadan eskiler artık anlamsız, atılır ve söylenir
    private func gidenleriGonder() async {
        guard !gidenlerGonderiliyor, !gidenler.isEmpty else { return }
        gidenlerGonderiliyor = true
        defer { gidenlerGonderiliyor = false }
        let eskiler = gidenler.filter { Date.now.timeIntervalSince(gidenZamani[$0.istekId ?? ""] ?? .now) > 600 }
        if !eskiler.isEmpty {
            gidenler.removeAll { g in eskiler.contains { $0.istekId == g.istekId } }
            uyari = "\(eskiler.count) istek 10 dakika içinde Mac'e ulaştırılamadı ve iptal edildi."
        }
        for i in gidenler {
            guard durum == .bagli else { return }
            await garantili(i, tekrarla: true)
        }
    }

    /// Cevabı beklenen istek; bağlantı yoksa ya da 10 sn'de cevap gelmezse nil
    func sor(_ i: UzakIstek) async -> UzakYanit? {
        var i = i
        i.istekId = UUID().uuidString
        return await kimlikleSor(i)
    }

    private func kimlikleSor(_ i: UzakIstek) async -> UzakYanit? {
        guard durum == .bagli, let id = i.istekId else { return nil }
        return await withCheckedContinuation { devam in
            bekleyenler[id] = devam
            gonder(i)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                self?.bekleyenler.removeValue(forKey: id)?.resume(returning: nil)
            }
        }
    }

    /// Cevabı beklenen ve hata gelirse uyarı gösteren istek; başarılıysa yanıtı döndürür
    @discardableResult
    func calistir(_ i: UzakIstek) async -> UzakYanit? {
        guard let y = await sor(i) else {
            if durum == .bagli { uyari = "Mac cevap vermedi." }
            return nil
        }
        if y.tip == .hata { uyari = y.mesaj; return nil }
        return y
    }

    func sohbetGonder(_ metin: String) { yap(UzakIstek(tip: .sohbetGonder, metin: metin)) }
    func cevapla(soru: UUID, secimNo: String?) { yap(UzakIstek(tip: .soruCevap, soruId: soru, secimNo: secimNo)) }
    func aksiyonAl(mesaj: UUID, aksiyon: UUID, kart: UUID? = nil) {
        yap(UzakIstek(tip: .aksiyonAl, mesajId: mesaj, aksiyonId: aksiyon, kartId: kart))
    }

    func apnsTokenAyarla(_ t: String) {
        apnsToken = t
        if durum == .bagli { gonder(Self.apnsIstegi(t)) }
    }

    private static func apnsIstegi(_ t: String) -> UzakIstek {
        #if DEBUG
        let ortam = "development"
        #else
        let ortam = "production"
        #endif
        return UzakIstek(tip: .apnsKaydet, cihaz: UIDevice.current.name, apnsToken: t, apnsOrtam: ortam)
    }

    /// Bildirim eylemi gibi uygulama arka plandayken: ayrı bir bağlantı açıp tek isteği iletir.
    /// Dönüş: Mac'in cevabı (nil = başarılı)
    static func tekSeferlik(_ istek: UzakIstek) async -> String? {
        guard let b = Anahtarlik.oku(), let url = url(b) else { return "Eşleme yok" }
        let g = URLSession.shared.webSocketTask(with: url)
        g.resume()
        defer { g.cancel(with: .goingAway, reason: nil) }
        func yolla(_ i: UzakIstek) async throws {
            let veri = try JSONEncoder().encode(i)
            try await g.send(.string(String(decoding: veri, as: UTF8.self)))
        }
        do {
            try await yolla(UzakIstek(tip: .merhaba, token: b.token, cihaz: UIDevice.current.name))
            try await yolla(istek)
            // İlk cevap merhabanın durum mesajı; isteğin sonucu tamam/hata olarak gelir
            for _ in 0..<5 {
                let m = try await g.receive()
                let d: Data
                switch m {
                case .string(let s): d = Data(s.utf8)
                case .data(let x): d = x
                @unknown default: continue
                }
                guard let y = try? JSONDecoder().decode(UzakYanit.self, from: d) else { continue }
                if y.tip == .tamam { return nil }
                if y.tip == .hata { return y.mesaj ?? "Hata" }
            }
            return "Mac cevap vermedi"
        } catch {
            return error.localizedDescription
        }
    }
}

/// Eşleme bilgisi (gizli anahtar içerir) Keychain'de, yalnız bu cihazda
enum Anahtarlik {
    private static let servis = "com.recepkaancaglar.macasistan.mobil.esleme"

    private static var sorgu: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: servis, kSecAttrAccount as String: "mac"]
    }

    static func oku() -> EslemeBilgisi? {
        var q = sorgu
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var sonuc: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &sonuc) == errSecSuccess, let d = sonuc as? Data else { return nil }
        return try? JSONDecoder().decode(EslemeBilgisi.self, from: d)
    }

    static func yaz(_ b: EslemeBilgisi) {
        sil()
        guard let d = try? JSONEncoder().encode(b) else { return }
        var q = sorgu
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func sil() { SecItemDelete(sorgu as CFDictionary) }
}

/// Saatli yapılacakları telefonun kendi yerel bildirimi olarak kurar: Mac uyusa, kapansa ya da internet
/// gitse bile hatırlatma tam zamanında gelir. Mac'ten her güncel liste geldiğinde baştan kurulur.
enum HatirlatmaPlani {
    private static let onEk = "gorev-"

    static func guncelle(_ gorevler: [Gorev], bugun: String) {
        let takvim = Calendar.current
        let gunBicimi = DateFormatter()
        gunBicimi.dateFormat = "yyyy-MM-dd"
        gunBicimi.locale = Locale(identifier: "en_US_POSIX")
        let bugunTarih = gunBicimi.date(from: bugun) ?? takvim.startOfDay(for: .now)

        var istekler: [UNNotificationRequest] = []
        for g in gorevler {
            guard let saat = g.saat, let (sa, dk) = cozSaat(saat) else { continue }
            let gunler: [Date]
            if g.tekrar == "gunluk" || g.tarih == nil {
                // Mac'te tarihsiz saatli iş de bitene kadar her gün hatırlatılır
                if g.tekrar != "gunluk" && g.tamam { continue }
                gunler = (0..<7).compactMap { takvim.date(byAdding: .day, value: $0, to: bugunTarih) }
                    .filter { !($0 == bugunTarih && g.tamam(bugun: bugun)) }
            } else {
                guard !g.tamam, let t = g.tarih.flatMap(gunBicimi.date(from:)) else { continue }
                gunler = [t]
            }
            for gun in gunler {
                var b = takvim.dateComponents([.year, .month, .day], from: gun)
                b.hour = sa; b.minute = dk
                guard let an = takvim.date(from: b), an > .now else { continue }
                let icerik = UNMutableNotificationContent()
                icerik.title = "Hatırlatma"
                icerik.body = g.baslik
                icerik.sound = .default
                icerik.threadIdentifier = "hatirlatma"
                istekler.append(UNNotificationRequest(identifier: "\(onEk)\(g.id.uuidString)-\(gunBicimi.string(from: gun))",
                                                      content: icerik,
                                                      trigger: UNCalendarNotificationTrigger(dateMatching: b, repeats: false)))
            }
        }
        // iOS bir uygulama için en fazla 64 bekleyen bildirim tutar; en yakınlar öncelikli
        istekler.sort { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantFuture
                        < ($1.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantFuture }
        let merkez = UNUserNotificationCenter.current()
        merkez.getPendingNotificationRequests { bekleyen in
            merkez.removePendingNotificationRequests(withIdentifiers: bekleyen.map(\.identifier).filter { $0.hasPrefix(onEk) })
            for i in istekler.prefix(50) { merkez.add(i) }
        }
    }

    private static func cozSaat(_ s: String) -> (Int, Int)? {
        let p = s.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, (0..<24).contains(p[0]), (0..<60).contains(p[1]) else { return nil }
        return (p[0], p[1])
    }
}
