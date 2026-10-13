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


/// Asistanın sana sunduğu soru ya da öneri kartı.
struct Kart: Codable, Identifiable, Equatable {
    enum Tur: String, Codable { case soru, oneri, gorev, bilgi }
    enum Durum: String, Codable {
        case bekliyor, cevaplandi, onaylandi, reddedildi
        case kendiOnerisi = "kendi önerisiyle kapattı"
        case yapildi = "kendisi yaptı"
    }
    var id = UUID()
    var tur: Tur
    var baslik: String
    var aciklama: String = ""
    var proje: String? = nil
    /// Öneri onaylanırsa ilgili projede Claude Code'a verilecek istek
    var claudeIstek: String? = nil
    /// tur == .gorev için önerilen tarih/saat
    var gorevTarih: String? = nil
    var gorevSaat: String? = nil
    var olusturma: Date = .now
    var durum: Durum = .bekliyor
    var cevap: String? = nil
    /// Kart üzerine asistanla yapılan konuşma
    var mesajlar: [SohbetMesaji]? = nil
    /// Kart konuşmasının claude oturumu
    var oturum: String? = nil
    var redNedeni: String? = nil
    /// Ertelendiyse bu ana kadar bekleyenlerde görünmez
    var erteleBitis: Date? = nil

    var ertelendi: Bool { (erteleBitis ?? .distantPast) > .now }

    var konusmaVar: Bool { !(mesajlar ?? []).isEmpty }
    var kullaniciMesajlari: [String] { (mesajlar ?? []).filter { $0.rol == .sen }.map(\.metin) }
}

struct Gorev: Codable, Identifiable, Equatable {
    var id = UUID()
    var baslik: String
    /// "yyyy-MM-dd"; nil = her gün geçerli değil, sadece açık iş
    var tarih: String? = nil
    /// "HH:mm"; doluysa o saatte bildirim gelir
    var saat: String? = nil
    /// "gunluk" = her gün tekrar eder
    var tekrar: String? = nil
    var tamam: Bool = false
    var tamamTarih: String? = nil
    var kaynak: String = "sen"
    var bildirildi: String? = nil   // son bildirim günü
}

// MARK: - Uzak protokol

/// QR kodundaki eşleme bilgisi
struct EslemeBilgisi: Codable, Equatable {
    var host: String        // Tailscale MagicDNS adı (ör. macbook.tail1234.ts.net)
    var port: Int
    var token: String       // paylaşılan gizli anahtar
    var macAdi: String
}

/// Telefondan Mac'e. `istekId` doluysa Mac cevabı aynı kimlikle döndürür.
struct UzakIstek: Codable {
    enum Tip: String, Codable {
        case merhaba, apnsKaydet
        // Sohbet
        case sohbetGonder, yeniSohbet, arsivDetay, sohbeteDevam, arsivSil
        // Öneri / izin
        case aksiyonAl, soruCevap
        // Şimdi
        case dusun, brifing, bekciTara, donus, duraklat, devamEt, olaylar
        // Kartlar
        case kartYaz, kartIslem, kartAksiyon, kartGuncelle
        // Yapılacaklar
        case gorevEkle, gorevDegistir, gorevSil
        // Terminal
        case terminalEkran, terminalYaz, terminalTus, terminalKapat, yeniKabuk, projeler
        case terminalDevam, terminalUnut      // yeniden başlatmada kapanan oturumlar
        case canliBaslat, canliBoyut, canliBitir  // canlı terminal yayını (baytlar ikili WebSocket çerçevesiyle)
        // Ben
        case ben, benKaydet, ayarlarKaydet
        // Gece Ajanı
        case geceBaslat, geceDurdur, geceKarar, geceYama, geceGunlugu, geceArsivle, geceOneri
    }
    var tip: Tip
    var istekId: String? = nil
    var token: String? = nil        // merhaba
    var cihaz: String? = nil        // merhaba / apnsKaydet
    var metin: String? = nil        // sohbet, kart cevabı, red nedeni, terminale yazı, ben.md…
    var soruId: UUID? = nil         // soruCevap
    var secimNo: String? = nil      // soruCevap; nil = reddet (Esc)
    var mesajId: UUID? = nil        // aksiyonAl
    var aksiyonId: UUID? = nil      // aksiyonAl
    var kartId: UUID? = nil         // kart işlemleri; aksiyonAl kart konuşmasındaysa
    var islem: String? = nil        // kartIslem: onayla, reddet, tamamla, gec, yaptim, ertele, ertelemeyiKaldir, kendiOnerisi
    var sure: Double? = nil         // ertele (sn; nil = yarın sabah) / duraklat (dk; nil = yarın sabah)
    var kart: Kart? = nil           // kartGuncelle
    var gorevId: UUID? = nil
    var saat: String? = nil         // gorevEkle "HH:mm"
    var hergun: Bool? = nil         // gorevEkle
    var arsivId: UUID? = nil
    var terminalId: String? = nil
    var tus: String? = nil          // terminalTus: esc, ctrlc, enter, yukari, asagi, tab
    var sutun: Int? = nil           // canlı terminal boyutu
    var satir: Int? = nil
    var proje: String? = nil        // donus / yeniKabuk
    var ayarlar: UzakAyarlar? = nil
    var apnsToken: String? = nil    // apnsKaydet
    var apnsOrtam: String? = nil    // "development" | "production"
    var laBaslatToken: String? = nil   // apnsKaydet: canlı kartı push ile başlatma adresi (iOS 17.2+)
    var laToken: String? = nil         // apnsKaydet: açık canlı kartın güncelleme adresi; "" = kart kapandı
    var projeler: [String]? = nil      // geceBaslat
    var zaman: Date? = nil             // geceBaslat: sabah saati
    var gece: String? = nil            // geceKarar / geceYama: gecenin kimliği
    var oneriId: String? = nil         // geceKarar / geceYama (islem: uygula, reddet, konus); geceOneri (islem: isle, vazgec, kaldir)
}

/// Mac'ten telefona
struct UzakYanit: Codable {
    enum Tip: String, Codable { case durum, tamam, hata, veri, canliBitti }
    var tip: Tip
    var istekId: String? = nil
    var durum: UzakDurum? = nil
    var mesaj: String? = nil
    // tip == .veri
    var metin: String? = nil            // terminal ekranı, olay özeti, ben.md
    var metin2: String? = nil           // öğrenilenler
    var liste: [String]? = nil          // proje adları
    var mesajlar: [SohbetMesaji]? = nil // arşiv sohbeti
    var geceOlaylari: [GeceOlayi]? = nil  // geceGunlugu
}

/// Telefondan değiştirilebilen ayarlar
struct UzakAyarlar: Codable, Equatable {
    var gunlukSoruLimiti: Int
    var dusunmeAraligiDk: Int
    var dusunmeModeli: String
    var sohbetModeli: String
    var sabahBrifingi: Bool
    var bekciAktif: Bool
    var mailAktif: Bool
}

struct UzakDurum: Codable, Equatable {
    var macAdi: String
    // Sohbet
    var sohbet: [SohbetMesaji]
    var sohbetBekliyor: Bool
    var arsiv: [UzakArsiv]
    // Terminal
    var terminaller: [UzakTerminal]
    var kayipTerminaller: [UzakTerminal]    // Mac yeniden başlarken kapananlar (devam ettirilebilir)
    // Kartlar
    var kartlar: [Kart]                 // bekleyen + ertelenen + son 30 geçmiş
    var kartBekliyor: [UUID]            // asistanın cevap yazdığı kartlar
    var bekleyenKart: Int
    // Yapılacaklar
    var gorevler: [Gorev]
    var bugun: String                   // Mac'e göre bugünün tarihi (yyyy-MM-dd)
    // Şimdi
    var simdi: String
    var simdiProje: String?
    var durumNotu: String?
    var sonDusunme: Date?
    var dusunuyor: Bool
    var sonHata: String?
    var brifingHazirlaniyor: Bool
    var duraklatBitis: Date?
    var bugunProjeler: [UzakProjeSure]
    var haftalikOdak: [UzakProjeSure]       // son 7 gün, eskiden yeniye; ad = "Pzt", "Sal"…
    var simdiBaslangic: Date?               // şu anki etkinliğin başladığı an
    var bekci: [UzakBulgu]
    var bekciTariyor: Bool
    var sonBekciTarama: Date?
    // Ben / sağlık
    var ayarlar: UzakAyarlar
    var beyinDurumu: String             // iyi, uyari, hata, bilinmiyor
    var beyinNotu: String?
    var hookKurulu: Bool
    var erisimIzni: Bool
    // Gece Ajanı: çalışan ya da son gece
    var gece: GeceCalismasi? = nil
    /// Sohbetten gelen gece görevi önerileri
    var geceOnerileri: [GeceGorevOnerisi]? = nil
}

struct UzakArsiv: Codable, Equatable, Identifiable {
    var id: UUID
    var baslik: String
    var ozet: String?
    var bitis: Date
    var mesajSayisi: Int
}

struct UzakTerminal: Codable, Equatable, Identifiable {
    var id: String
    var ad: String
    var kabuk: Bool
    var durum: String       // "çalışıyor", "sıra sende", "izin bekliyor", "açık", "kapandı"
    var istek: String
}

struct UzakProjeSure: Codable, Equatable { var ad: String; var dakika: Int }

struct UzakBulgu: Codable, Equatable, Identifiable {
    var id: String
    var proje: String
    var baslik: String
    var aciklama: String
    var oncelik: Int        // 0 acil, 1 önemli, 2 bilgi
}

/// Canlı terminal baytları ikili WebSocket çerçevesiyle taşınır: [kimlik uzunluğu (1 bayt)][kimlik][baytlar]
enum CanliCerceve {
    static func paketle(_ terminalId: String, _ baytlar: ArraySlice<UInt8>) -> Data {
        let id = Array(terminalId.utf8.prefix(255))
        var d = Data(capacity: 1 + id.count + baytlar.count)
        d.append(UInt8(id.count))
        d.append(contentsOf: id)
        d.append(contentsOf: baytlar)
        return d
    }

    static func ac(_ d: Data) -> (String, ArraySlice<UInt8>)? {
        let b = [UInt8](d)
        guard let n = b.first.map(Int.init), b.count >= 1 + n, let id = String(bytes: b[1..<(1 + n)], encoding: .utf8) else { return nil }
        return (id, b[(1 + n)...])
    }
}
