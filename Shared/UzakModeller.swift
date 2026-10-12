import Foundation

// Mac (MacAsistan) ile iPhone (MacAsistan Mobil) arasında paylaşılan modeller ve uzak bağlantı protokolü.
// Bağlantı: Tailscale özel ağı üzerinden WebSocket, her mesaj tek bir JSON.

struct SohbetMesaji: Codable, Identifiable, Equatable {
    enum Rol: String, Codable { case sen, asistan }
    var id = UUID()
    var rol: Rol
    var metin: String
    var ts: Date = .now
    /// Asistanın bu mesajda önerdiği, tek tıkla Claude Code'da başlatılabilecek işler
    var aksiyonlar: [AksiyonOnerisi]? = nil
    /// Terminaldeki Claude Code'un sorduğu soru (izin vb.); cevap butonları buradan
    var terminalSorusu: TerminalSorusu? = nil
}

/// Uygulama içi terminaldeki Claude Code'un ekranda beklettiği seçimli soru (çoğunlukla izin isteği)
struct TerminalSorusu: Codable, Identifiable, Equatable {
    struct Secenek: Codable, Equatable, Hashable {
        var no: String          // ekrandaki numara; bu tuş gönderilerek seçilir
        var metin: String
    }
    var id = UUID()
    var oturum: String          // TerminalOturumu.id
    var proje: String?
    var izin: Bool              // notification_type == permission_prompt
    var soru: String            // "Do you want to proceed?"
    var ayrinti: String         // araç / komut (ekrandan)
    var secenekler: [Secenek]
    var cevap: String? = nil    // verilen cevap ya da "geçersiz"
}

struct AksiyonOnerisi: Codable, Identifiable, Equatable {
    var id = UUID()
    var proje: String?
    var istek: String               // Claude Code isteği ya da (kabuk ise) kabuk komutu
    var baslatildi: Date? = nil
    /// Asistanın seçtiği açık terminal (kısa kimlik); yoksa projeye göre bulunur
    var oturum: String? = nil
    /// true: Claude Code isteği değil, kabuk terminalinde çalıştırılacak komut
    var kabuk: Bool? = nil
    /// Onaydan sonra ne olduğu: "Akoria terminaline gönderildi", "yeni terminalde başlatıldı"…
    var sonuc: String? = nil
}


// MARK: - Uzak protokol

/// QR kodundaki eşleme bilgisi
struct EslemeBilgisi: Codable, Equatable {
    var host: String        // Tailscale MagicDNS adı (ör. macbook.tail1234.ts.net)
    var port: Int
    var token: String       // paylaşılan gizli anahtar
    var macAdi: String
}

/// Telefondan Mac'e
struct UzakIstek: Codable {
    enum Tip: String, Codable { case merhaba, sohbetGonder, soruCevap, aksiyonAl, apnsKaydet }
    var tip: Tip
    var token: String? = nil        // merhaba
    var cihaz: String? = nil        // merhaba / apnsKaydet
    var metin: String? = nil        // sohbetGonder
    var soruId: UUID? = nil         // soruCevap
    var secimNo: String? = nil      // soruCevap; nil = reddet (Esc)
    var mesajId: UUID? = nil        // aksiyonAl
    var aksiyonId: UUID? = nil      // aksiyonAl
    var apnsToken: String? = nil    // apnsKaydet
    var apnsOrtam: String? = nil    // "development" | "production"
}

/// Mac'ten telefona
struct UzakYanit: Codable {
    enum Tip: String, Codable { case durum, tamam, hata }
    var tip: Tip
    var durum: UzakDurum? = nil
    var mesaj: String? = nil
}

struct UzakDurum: Codable, Equatable {
    var macAdi: String
    var sohbet: [SohbetMesaji]
    var sohbetBekliyor: Bool
    var terminaller: [UzakTerminal]
    var bekleyenKart: Int
}

struct UzakTerminal: Codable, Equatable, Identifiable {
    var id: String
    var ad: String
    var kabuk: Bool
    var durum: String       // "çalışıyor", "sıra sende", "izin bekliyor", "kapandı"…
    var istek: String
}
