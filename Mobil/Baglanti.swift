import Foundation
import UIKit
import Security

/// Mac'teki MacAsistan'a Tailscale üzerinden WebSocket bağlantısı.
@MainActor
final class Baglanti: ObservableObject {
    static let shared = Baglanti()

    enum Durum: Equatable { case eslenmedi, baglaniyor, bagli, kopuk(String) }

    @Published private(set) var durum: Durum = .eslenmedi
    @Published private(set) var veri: UzakDurum?
    @Published private(set) var esleme: EslemeBilgisi?
    @Published var uyari: String?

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
    }

    func kes() {
        aktif = false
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
                    case .data(let d): self.isle(d)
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
        if y.tip == .durum, let v = y.durum {
            veri = v
            durum = .bagli
            deneme = 0
        }
        // Beklenen bir isteğin cevabıysa ona ilet; değilse hata kullanıcıya gösterilir
        if let id = y.istekId, let devam = bekleyenler.removeValue(forKey: id) {
            devam.resume(returning: y)
            return
        }
        if y.tip == .hata {
            uyari = y.mesaj
            if y.mesaj?.contains("Eşleme geçersiz") == true { aktif = false }
        }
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

    /// Cevabı beklenmeyen istek (hata gelirse uyarı olarak gösterilir)
    func yap(_ i: UzakIstek) {
        var i = i
        i.istekId = nil
        gonder(i)
    }

    /// Cevabı beklenen istek; bağlantı yoksa ya da 10 sn'de cevap gelmezse nil
    func sor(_ i: UzakIstek) async -> UzakYanit? {
        guard durum == .bagli else { return nil }
        var i = i
        let id = UUID().uuidString
        i.istekId = id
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
