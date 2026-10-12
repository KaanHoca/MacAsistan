import AppKit

/// Onaylanan aksiyonları yürütür. Claude Code işi, kontrol sende kalsın diye MacAsistan'ın içindeki
/// terminal penceresinde etkileşimli olarak başlar; bitince hook'lar üzerinden asistana haber verir.
@MainActor
enum Aksiyon {
    /// Onaylanan öneriyi yürütür: o projede açık uygun bir terminal varsa oraya gönderir, yoksa yenisini açar.
    /// Dönüş: kullanıcıya gösterilecek kısa sonuç
    @discardableResult
    static func yurut(_ a: AksiyonOnerisi) -> String {
        a.kabuk == true ? komutCalistir(a) : claudeBaslat(proje: a.proje, istek: a.istek, oturum: a.oturum)
    }

    @discardableResult
    static func claudeBaslat(proje: String?, istek: String, oturum: String? = nil) -> String {
        let t = TerminalYonetici.shared
        if let o = t.hedef(tur: .claude, proje: proje, oturum: oturum) {
            return t.claudeyaGonder(o, istek: istek)
                ? "\(o.ad) terminalindeki Claude Code'a gönderildi"
                : "\(o.ad) terminalinde Claude Code çalışıyor; bitince gönderilecek"
        }
        var dizin = Paths.projeler
        if let proje {
            let aday = Paths.projeler.appendingPathComponent(proje)
            if FileManager.default.fileExists(atPath: aday.path) { dizin = aday }
        }
        t.baslat(dizin: dizin, proje: proje, istek: istek)
        return "Yeni terminalde Claude Code başlatıldı"
    }

    /// Kabuk komutunu o projenin boştaki kabuğunda çalıştırır; yoksa (ya da hepsi meşgulse) yeni kabuk açar
    private static func komutCalistir(_ a: AksiyonOnerisi) -> String {
        let t = TerminalYonetici.shared
        if let o = t.hedef(tur: .kabuk, proje: a.proje, oturum: a.oturum, bosta: true) {
            t.yaz(o, a.istek)
            t.sec(o)
            return "\(o.ad) terminalinde çalıştırıldı"
        }
        let o = t.yeniKabuk(proje: a.proje)
        // Kabuk açılırken yazılanlar tty'de bekler; zsh hazır olunca okur
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { t.yaz(o, a.istek) }
        return "Yeni terminalde çalıştırıldı"
    }

    /// Kabuk için tek tırnaklı güvenli alıntı
    static func tirnak(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
