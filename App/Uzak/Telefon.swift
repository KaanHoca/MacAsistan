import Foundation
import AppKit
import CoreImage
import CryptoKit
import UserNotifications
import Network

/// Tüm bildirimler buradan geçer: Mac'te gösterilir, Mac başında değilsen eşlenmiş iPhone'a da push gider.
@MainActor
enum Bildirim {
    static func gonder(_ icerik: UNMutableNotificationContent, id: String = UUID().uuidString, telefona: Bool = true) {
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: icerik, trigger: nil))
        if telefona { Telefon.shared.ilet(icerik, id: id) }
    }
}

/// iPhone eşlemesi (QR), Tailscale adresi ve APNs ile doğrudan push.
@MainActor
final class Telefon: ObservableObject {
    static let shared = Telefon()

    struct Cihaz: Codable, Equatable {
        var ad: String
        var apnsToken: String
        var ortam: String           // development | production
        var guncellendi: Date
        /// Canlı kartı (Live Activity) push ile başlatma adresi ve açık kartın güncelleme adresi
        var laBaslatToken: String? = nil
        var laToken: String? = nil
    }
    struct Kayit: Codable {
        var token: String
        var port: Int = 47811
        var cihazlar: [Cihaz] = []
    }

    static let mobilBundle = "com.recepkaancaglar.macasistan.mobil"
    static let takim = "SFHA5C9GZS"
    /// Mac başında sayılmak için en fazla bu kadar saniye boşta olunabilir
    static let bostaEsigi: Double = 120

    @Published private(set) var kayit: Kayit?
    @Published private(set) var tailscaleAdi: String?
    @Published private(set) var sonHata: String?
    @Published var bagliCihazlar: [String] = []

    private var dosya: URL { Paths.root.appendingPathComponent("uzak.json") }
    private var kuyrukDosyasi: URL { Paths.root.appendingPathComponent("push-kuyrugu.json") }

    /// İnternet yokken gönderilemeyen push'lar; bağlantı gelince sırayla denenir, 12 saatten eskisi atılır
    private struct Bekleyen: Codable { var veri: Data; var cihaz: Cihaz; var id: String; var zaman: Date }
    private var kuyruk: [Bekleyen] = []
    private var kuyrukGonderiliyor = false
    private let yolIzleyici = NWPathMonitor()
    private var kuyrukZamanlayici: Timer?
    var anahtarKlasoru: URL { Paths.root.appendingPathComponent("apns") }

    private init() {
        kayit = JSONDosya.oku(dosya, Kayit.self)
        kuyruk = JSONDosya.oku(kuyrukDosyasi, [Bekleyen].self) ?? []
        yolIzleyici.pathUpdateHandler = { [weak self] yol in
            guard yol.status == .satisfied else { return }
            Task { @MainActor in await self?.kuyruguGonder() }
        }
        yolIzleyici.start(queue: .main)
        kuyrukZamanlayici = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.kuyruguGonder() }
        }
    }

    var kuyruktaki: Int { kuyruk.count }

    private func kuyruguKaydet() { JSONDosya.yaz(kuyrukDosyasi, kuyruk) }

    private func kuyruguGonder() async {
        guard !kuyrukGonderiliyor, !kuyruk.isEmpty else { return }
        kuyrukGonderiliyor = true
        defer { kuyrukGonderiliyor = false }
        kuyruk.removeAll { Date.now.timeIntervalSince($0.zaman) > 12 * 3600 }
        var kalan: [Bekleyen] = []
        for b in kuyruk {
            // İlk geçici hatada dur: internet hâlâ yok demektir, kalanlar sonra
            if !kalan.isEmpty { kalan.append(b); continue }
            if await gonder(b.veri, cihaz: b.cihaz, id: b.id) == .gecici { kalan.append(b) }
        }
        kuyruk = kalan
        kuyruguKaydet()
        objectWillChange.send()
    }

    var eslendi: Bool { kayit != nil }

    // MARK: Eşleme

    /// Yeni gizli anahtar üretir (eski eşlemeler geçersiz olur) ve sunucuyu başlatır
    func eslemeOlustur() {
        var bayt = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bayt.count, &bayt)
        let token = Data(bayt).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        kayit = Kayit(token: token)
        kaydet()
        UzakSunucu.shared.baslat()
        tailscaleYenile()
    }

    func eslemeyiKaldir() {
        UzakSunucu.shared.durdur()
        kayit = nil
        try? FileManager.default.removeItem(at: dosya)
    }

    private func kaydet() {
        guard let kayit else { return }
        JSONDosya.yaz(dosya, kayit)
        // Gizli anahtar içeriyor: yalnız kullanıcı okuyabilsin
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dosya.path)
    }

    func cihazKaydet(ad: String, apnsToken: String, ortam: String) {
        guard var k = kayit else { return }
        let eski = k.cihazlar.first { $0.ad == ad }
        k.cihazlar.removeAll { $0.apnsToken == apnsToken || $0.ad == ad }
        k.cihazlar.append(Cihaz(ad: ad, apnsToken: apnsToken, ortam: ortam, guncellendi: .now,
                                laBaslatToken: eski?.laBaslatToken, laToken: eski?.laToken))
        kayit = k
        kaydet()
    }

    /// Telefon canlı kart adreslerini bildirdi (laToken "" = kart kapandı)
    func canliKartKaydet(ad: String, baslat: String?, guncelle: String?) {
        guard var k = kayit, let i = k.cihazlar.firstIndex(where: { $0.ad == ad }) else { return }
        if let baslat { k.cihazlar[i].laBaslatToken = baslat.isEmpty ? nil : baslat }
        if let guncelle { k.cihazlar[i].laToken = guncelle.isEmpty ? nil : guncelle }
        kayit = k
        kaydet()
        CanliKart.shared.adresDegisti()
    }

    /// Canlı kart push'u (başlat / güncelle / bitir). Dönüş: başarılı mı
    @discardableResult
    func canliKartGonder(_ veri: Data, cihaz: Cihaz, token: String) async -> Bool {
        await gonder(veri, cihaz: cihaz, id: UUID().uuidString, token: token, canliKart: true) == .tamam
    }

    /// Tailscale'in bu Mac'e verdiği MagicDNS adı (ör. recep-macbook-air.tail1234.ts.net)
    func tailscaleYenile() {
        Task.detached {
            let ad = Self.tailscaleDNSAdi()
            await MainActor.run { self.tailscaleAdi = ad }
        }
    }

    nonisolated private static func tailscaleDNSAdi() -> String? {
        let adaylar = ["/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale"]
        guard let yol = adaylar.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: yol)
        p.arguments = ["status", "--json"]
        let cikti = Pipe()
        p.standardOutput = cikti
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let veri = cikti.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let j = try? JSONSerialization.jsonObject(with: veri) as? [String: Any],
              let ben = j["Self"] as? [String: Any],
              let dns = ben["DNSName"] as? String, !dns.isEmpty else { return nil }
        return dns.hasSuffix(".") ? String(dns.dropLast()) : dns
    }

    var eslemeBilgisi: EslemeBilgisi? {
        guard let kayit, let tailscaleAdi else { return nil }
        return EslemeBilgisi(host: tailscaleAdi, port: kayit.port, token: kayit.token,
                             macAdi: Host.current().localizedName ?? "Mac")
    }

    /// Telefonun tarayacağı QR (içerik: EslemeBilgisi JSON'u)
    func qrGorseli() -> NSImage? {
        guard let bilgi = eslemeBilgisi, let veri = try? JSONEncoder().encode(bilgi),
              let filtre = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filtre.setValue(veri, forKey: "inputMessage")
        filtre.setValue("M", forKey: "inputCorrectionLevel")
        guard let cikti = filtre.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: cikti)
        let resim = NSImage(size: rep.size)
        resim.addRepresentation(rep)
        return resim
    }

    // MARK: Push

    /// Kullanıcı Mac başında mı (son 2 dk'da girdi var ve ekran kilitli değil)
    var macBasinda: Bool {
        let kilitli = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        if kilitli { return false }
        let tipler: [CGEventType] = [.mouseMoved, .keyDown, .leftMouseDown, .scrollWheel]
        let bosta = tipler.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
        return bosta < Self.bostaEsigi
    }

    /// .p8 anahtarı: ~/.macasistan/apns/AuthKey_<KEYID>.p8
    var apnsAnahtari: (id: String, pem: String)? {
        let dosyalar = (try? FileManager.default.contentsOfDirectory(at: anahtarKlasoru, includingPropertiesForKeys: nil)) ?? []
        guard let url = dosyalar.first(where: { $0.lastPathComponent.hasPrefix("AuthKey_") && $0.pathExtension == "p8" }),
              let pem = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let id = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "AuthKey_", with: "")
        return (id, pem)
    }

    func ilet(_ icerik: UNMutableNotificationContent, id: String) {
        guard let kayit, !kayit.cihazlar.isEmpty, !macBasinda else { return }
        var aps: [String: Any] = [
            "alert": ["title": icerik.title, "body": icerik.body],
            "sound": "default",
            "thread-id": icerik.userInfo["terminal"] as? String ?? "macasistan",
        ]
        if !icerik.categoryIdentifier.isEmpty { aps["category"] = icerik.categoryIdentifier }
        var govde: [String: Any] = ["aps": aps, "id": id]
        for (k, v) in icerik.userInfo { if let k = k as? String, let v = v as? String { govde[k] = v } }
        guard let veri = try? JSONSerialization.data(withJSONObject: govde) else { return }
        for c in kayit.cihazlar {
            Task {
                if await gonder(veri, cihaz: c, id: id) == .gecici {
                    kuyruk.append(Bekleyen(veri: veri, cihaz: c, id: id, zaman: .now))
                    kuyruguKaydet()
                    objectWillChange.send()
                }
            }
        }
    }

    private enum PushSonucu { case tamam, kalici, gecici }

    private var jwt: (deger: String, zaman: Date)?

    private func jwtAl() -> String? {
        if let jwt, Date.now.timeIntervalSince(jwt.zaman) < 45 * 60 { return jwt.deger }
        guard let (kid, pem) = apnsAnahtari, let anahtar = try? P256.Signing.PrivateKey(pemRepresentation: pem) else {
            sonHata = "APNs anahtarı yok ya da okunamadı (~/.macasistan/apns/AuthKey_XXXX.p8)"
            return nil
        }
        func b64(_ d: Data) -> String {
            d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        let baslik = b64(Data(#"{"alg":"ES256","kid":"\#(kid)"}"#.utf8))
        let iddia = b64(Data(#"{"iss":"\#(Self.takim)","iat":\#(Int(Date.now.timeIntervalSince1970))}"#.utf8))
        let girdi = "\(baslik).\(iddia)"
        guard let imza = try? anahtar.signature(for: Data(girdi.utf8)) else { return nil }
        let deger = "\(girdi).\(b64(imza.rawRepresentation))"
        jwt = (deger, .now)
        return deger
    }

    private func gonder(_ veri: Data, cihaz: Cihaz, id: String, token: String? = nil, canliKart: Bool = false) async -> PushSonucu {
        guard let jwt = jwtAl() else { return .kalici }
        let sunucu = cihaz.ortam == "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com"
        guard let url = URL(string: "https://\(sunucu)/3/device/\(token ?? cihaz.apnsToken)") else { return .kalici }
        var istek = URLRequest(url: url)
        istek.httpMethod = "POST"
        istek.httpBody = veri
        istek.setValue("bearer \(jwt)", forHTTPHeaderField: "authorization")
        istek.setValue(canliKart ? Self.mobilBundle + ".push-type.liveactivity" : Self.mobilBundle, forHTTPHeaderField: "apns-topic")
        istek.setValue(canliKart ? "liveactivity" : "alert", forHTTPHeaderField: "apns-push-type")
        istek.setValue("10", forHTTPHeaderField: "apns-priority")
        istek.setValue(UUID(uuidString: id)?.uuidString ?? UUID().uuidString, forHTTPHeaderField: "apns-id")
        istek.timeoutInterval = 20
        do {
            let (cevap, yanit) = try await URLSession.shared.data(for: istek)
            let kod = (yanit as? HTTPURLResponse)?.statusCode ?? 0
            if kod == 200 {
                sonHata = nil
                return .tamam
            }
            let neden = (try? JSONSerialization.jsonObject(with: cevap) as? [String: Any])?["reason"] as? String ?? "?"
            sonHata = "APNs \(kod): \(neden)"
            if neden == "ExpiredProviderToken" { self.jwt = nil; return .gecici }
            // Apple tarafı geçici sorunlar yeniden denenir; geçersiz token vb. denenmez
            return kod == 429 || kod >= 500 ? .gecici : .kalici
        } catch {
            sonHata = "APNs: \(error.localizedDescription) — internet gelince gönderilecek"
            return .gecici
        }
    }
}
