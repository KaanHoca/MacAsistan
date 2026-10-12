import Foundation
import Combine

/// iPhone kilit ekranındaki canlı kartı (Live Activity) Mac'ten yönetir: Claude Code bir işe başlayınca
/// (Mac başında değilsen) kartı push ile başlatır, durum değiştikçe günceller, hepsi bitince kapatır.
@MainActor
final class CanliKart {
    static let shared = CanliKart()

    private var izleme: AnyCancellable?
    private var sonIsler: [ClaudeAktiviteAttributes.Is]?
    /// Başlatma push'u gönderilen cihazlar (kartın güncelleme adresi gelene kadar ikinci kart açılmasın)
    private var baslatilan: Set<String> = []

    func baslat() {
        // Claude'un çalışıyor/sıra sende geçişleri hook'larla AppState üzerinden gelir; soru ve oturum listesi
        // TerminalYonetici'den. Sık tetiklenir: biriktir, iş listesi aynıysa gönderme
        izleme = AppState.shared.objectWillChange.merge(with: TerminalYonetici.shared.objectWillChange)
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in Task { await self?.degisti() } }
    }

    /// Telefon yeni adres bildirdi: mevcut durumu hemen gönder
    func adresDegisti() {
        sonIsler = nil
        Task { await degisti() }
    }

    private func durum() -> ClaudeAktiviteAttributes.ContentState {
        typealias Is = ClaudeAktiviteAttributes.Is
        let isler: [Is] = TerminalYonetici.shared.oturumlar
            .filter { $0.tur == .claude && !$0.bitti }
            .map { o in
                let d = o.soru != nil ? Is.izin : (o.durum == .calisiyor || o.durum == .basliyor) ? Is.calisiyor : Is.sirasende
                return Is(id: o.id, ad: o.ad, durum: d, istek: String(o.istek.prefix(60)),
                          baslangic: (o.calismaBaslangici ?? o.baslangic).timeIntervalSince1970,
                          soruId: o.soru?.id.uuidString,
                          ayrinti: o.soru.map { String(($0.ayrinti.split(separator: "\n").last ?? "").prefix(80)) })
            }
            .sorted { sira($0) < sira($1) }
        // APNs yükü 4 KB ile sınırlı
        return .init(isler: Array(isler.prefix(4)), guncellendi: Date.now.timeIntervalSince1970)
    }

    private func sira(_ i: ClaudeAktiviteAttributes.Is) -> Int {
        i.durum == ClaudeAktiviteAttributes.Is.izin ? 0 : i.durum == ClaudeAktiviteAttributes.Is.calisiyor ? 1 : 2
    }

    private func degisti() async {
        let t = Telefon.shared
        guard let kayit = t.kayit else { return }
        let d = durum()
        guard d.isler != sonIsler else { return }
        sonIsler = d.isler
        let etkin = d.isler.contains { $0.durum != ClaudeAktiviteAttributes.Is.sirasende }

        for c in kayit.cihazlar {
            if let la = c.laToken {
                if etkin {
                    await t.canliKartGonder(yuk("update", d), cihaz: c, token: la)
                } else {
                    // Hepsi bitti: son durumu göster, 15 dk sonra kaybolsun
                    await t.canliKartGonder(yuk("end", d, ek: ["dismissal-date": Int(Date.now.timeIntervalSince1970) + 900]),
                                            cihaz: c, token: la)
                    t.canliKartKaydet(ad: c.ad, baslat: nil, guncelle: "")
                }
            } else if etkin, !t.macBasinda, let b = c.laBaslatToken, !baslatilan.contains(c.ad) {
                let ilk = d.izinBekleyen ?? d.isler.first
                let ek: [String: Any] = [
                    "attributes-type": "ClaudeAktiviteAttributes",
                    "attributes": ["macAdi": Host.current().localizedName ?? "Mac"],
                    "alert": ["title": "Claude Code · \(ilk?.ad ?? "")",
                              "body": d.izinBekleyen != nil ? "İzin bekliyor" : (ilk?.istek ?? "çalışıyor")],
                ]
                if await t.canliKartGonder(yuk("start", d, ek: ek), cihaz: c, token: b) { baslatilan.insert(c.ad) }
            }
        }
        // Yeni bir çalışma turunda kart yeniden başlatılabilsin
        if !etkin { baslatilan.removeAll() }
    }

    private func yuk(_ olay: String, _ d: ClaudeAktiviteAttributes.ContentState, ek: [String: Any] = [:]) -> Data {
        let durum = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(d))) ?? [:]
        var aps: [String: Any] = [
            "timestamp": Int(Date.now.timeIntervalSince1970),
            "event": olay,
            "content-state": durum,
            // Mac uyur ya da internet giderse kart "eskidi" görünsün
            "stale-date": Int(Date.now.timeIntervalSince1970) + 3600,
        ]
        for (k, v) in ek { aps[k] = v }
        return (try? JSONSerialization.data(withJSONObject: ["aps": aps])) ?? Data()
    }
}
