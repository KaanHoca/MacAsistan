import Foundation

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let root = home.appendingPathComponent(".macasistan")
    static let inbox = root.appendingPathComponent("inbox")          // hook olayları
    static let db = root.appendingPathComponent("olaylar.sqlite")
    static let hafiza = root.appendingPathComponent("hafiza")
    static let gunluk = hafiza.appendingPathComponent("gunluk")
    static let ben = hafiza.appendingPathComponent("ben.md")
    static let ogrenilenler = hafiza.appendingPathComponent("ogrenilenler.md")
    static let cevaplar = hafiza.appendingPathComponent("cevaplar.md")
    static let kartlar = root.appendingPathComponent("kartlar.json")
    static let gorevler = root.appendingPathComponent("gorevler.json")
    static let sohbet = root.appendingPathComponent("sohbet.json")
    static let sohbetler = root.appendingPathComponent("sohbetler")    // arşivlenmiş sohbetler
    static let ayarlar = root.appendingPathComponent("ayarlar.json")
    static let aksiyonlar = root.appendingPathComponent("aksiyonlar")  // onaylanan .command dosyaları
    static let bin = root.appendingPathComponent("bin")
    static let projeDurumuBetigi = bin.appendingPathComponent("proje-durumu.sh")
    static let bekci = root.appendingPathComponent("bekci.json")
    static let toparlamaRaporu = hafiza.appendingPathComponent("toparlama.md")
    static let hafizaYedek = hafiza.appendingPathComponent("yedek")
    static let projeler = home.appendingPathComponent("Desktop/Projeler")
    static let sonDevlog = projeler.appendingPathComponent("SON-DEVLOG.md")

    static func hazirla() {
        for d in [root, inbox, hafiza, gunluk, aksiyonlar, sohbetler, bin, hafizaYedek] {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        // Salt okunur git özet betiğini paket içinden kur (sohbet ve brifingler kullanır)
        if let kaynak = Bundle.main.url(forResource: "proje-durumu", withExtension: "sh") {
            try? FileManager.default.removeItem(at: projeDurumuBetigi)
            try? FileManager.default.copyItem(at: kaynak, to: projeDurumuBetigi)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: projeDurumuBetigi.path)
        }
    }
}

/// Gözlemcilerin ürettiği ham olay.
struct Olay {
    enum Kaynak: String { case uygulama, proje, claude, mail, sistem, asistan }
    var ts: Date = .now
    var kaynak: Kaynak
    var tur: String                 // "odak", "dosya", "commit", "istek", "oturum-basladi", "bosta"…
    var proje: String? = nil
    var uygulama: String? = nil
    var baslik: String? = nil
    var detay: String? = nil
    var sure: TimeInterval? = nil   // odak segmentleri için saniye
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

/// "Yeni sohbet" denince arşive kaldırılan konuşma.
struct ArsivSohbet: Codable, Identifiable, Equatable {
    var id = UUID()
    var baslik: String
    var ozet: String?          // nil = henüz özetlenmedi
    var baslangic: Date
    var bitis: Date
    var oturum: String?
    var mesajlar: [SohbetMesaji]

    var url: URL { Paths.sohbetler.appendingPathComponent("\(id.uuidString).json") }
}

struct Ayarlar: Codable {
    var gunlukSoruLimiti = 5
    var dusunmeAraligiDk = 45
    var dusunmeModeli = "sonnet"
    var sohbetModeli = "opus"
    var haricUygulamalar = ["net.whatsapp.WhatsApp", "desktop.WhatsApp", "com.recepkaancaglar.macasistan"]
    var bostaEsigiSn: Double = 300
    var mailAktif = true
    /// Projeye bu kadar saat ara verince "nerede kalmıştın" notu gelir
    var donusEsigiSaat: Double = 24
    var sabahBrifingi = true
    var bekciAktif = true

    init() {}

    /// Yeni alanlar eklendiğinde eski ayarlar.json bozulmasın diye eksik anahtarlar varsayılana düşer.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let v = Ayarlar()
        gunlukSoruLimiti = try c.decodeIfPresent(Int.self, forKey: .gunlukSoruLimiti) ?? v.gunlukSoruLimiti
        dusunmeAraligiDk = try c.decodeIfPresent(Int.self, forKey: .dusunmeAraligiDk) ?? v.dusunmeAraligiDk
        dusunmeModeli = try c.decodeIfPresent(String.self, forKey: .dusunmeModeli) ?? v.dusunmeModeli
        sohbetModeli = try c.decodeIfPresent(String.self, forKey: .sohbetModeli) ?? v.sohbetModeli
        haricUygulamalar = try c.decodeIfPresent([String].self, forKey: .haricUygulamalar) ?? v.haricUygulamalar
        bostaEsigiSn = try c.decodeIfPresent(Double.self, forKey: .bostaEsigiSn) ?? v.bostaEsigiSn
        mailAktif = try c.decodeIfPresent(Bool.self, forKey: .mailAktif) ?? v.mailAktif
        donusEsigiSaat = try c.decodeIfPresent(Double.self, forKey: .donusEsigiSaat) ?? v.donusEsigiSaat
        sabahBrifingi = try c.decodeIfPresent(Bool.self, forKey: .sabahBrifingi) ?? v.sabahBrifingi
        bekciAktif = try c.decodeIfPresent(Bool.self, forKey: .bekciAktif) ?? v.bekciAktif
    }
}

enum Tarih {
    static let gun: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "tr_TR"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    static let saat: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "tr_TR"); f.dateFormat = "HH:mm"; return f
    }()
    static let uzun: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "tr_TR"); f.dateFormat = "d MMMM yyyy EEEE HH:mm"; return f
    }()
    static var bugun: String { gun.string(from: .now) }
}

enum JSONDosya {
    static func oku<T: Decodable>(_ url: URL, _ tip: T.Type) -> T? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(T.self, from: d)
    }
    static func yaz<T: Encodable>(_ url: URL, _ deger: T) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(deger) { try? d.write(to: url, options: .atomic) }
    }
}
