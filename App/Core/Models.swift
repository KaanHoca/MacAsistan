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
    /// Kullanıcının araştırma arşivi. Finder adı ayrışık Unicode (NFD) olabilir; diskteki asıl adı kullanılır.
    static let arastirmaAdi = "AraştırmaAlanı"
    static var arastirma: URL {
        let icerik = (try? FileManager.default.contentsOfDirectory(atPath: projeler.path)) ?? []
        return projeler.appendingPathComponent(icerik.first { $0 == arastirmaAdi } ?? arastirmaAdi)
    }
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
    /// "Pzt", "Sal"… (Şimdi panelindeki haftalık grafik)
    static func kisaGun(_ d: Date) -> String { kisaGunBicimi.string(from: d) }
    private static let kisaGunBicimi: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "tr_TR"); f.dateFormat = "EEE"; return f
    }()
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
