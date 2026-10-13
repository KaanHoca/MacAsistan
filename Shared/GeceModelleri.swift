import Foundation

// Gece Ajanı: sen uyurken projelerinin yalıtılmış kopyalarında çalışan Claude Code işçileri.
// Mac ve iPhone ortak modelleri (UzakDurum içinde telefona da gider).

/// Bir işçinin yaptığı (ya da yapacağı) tek iş
struct GeceIsi: Codable, Identifiable, Hashable {
    enum Rol: String, Codable, CaseIterable {
        case kesif, deney, arastirma, sorgu, gorev, inceleme
        var ad: String {
            switch self {
            case .kesif: "Keşif"
            case .deney: "Deney"
            case .arastirma: "Araştırma"
            case .sorgu: "Sorgulama"
            case .gorev: "Görev"
            case .inceleme: "İnceleme"
            }
        }
        var ikon: String {
            switch self {
            case .kesif: "magnifyingglass"
            case .deney: "flask"
            case .arastirma: "globe"
            case .sorgu: "questionmark.diamond"
            case .gorev: "hammer"
            case .inceleme: "checkmark.seal"
            }
        }
        /// Kopyada derleme yapabilen ağır işler: aynı anda yalnız biri çalışır
        var agir: Bool { self == .deney || self == .gorev || self == .inceleme }
    }
    enum Durum: String, Codable { case sirada = "sırada", calisiyor = "çalışıyor", bitti, basarisiz = "başarısız", atlandi = "atlandı" }

    var id: String
    var rol: Rol
    var proje: String
    var baslik: String
    var talimat: String
    /// Bu iş, başka bir işin kopyasında ve o bittikten sonra çalışır (görev → inceleme)
    var sonra: String? = nil
    var durum: Durum = .sirada
    var baslangic: Date? = nil
    var bitis: Date? = nil
    /// API eşdeğeri maliyet (USD) ve toplam token
    var maliyet: Double = 0
    var token: Int = 0
    var ozet: String? = nil
    var derleme: String? = nil
    /// Kopyada değişen satır sayısı (yama varsa)
    var yamaSatir: Int? = nil
    var hata: String? = nil
    /// İşçinin Claude Code oturumu (sabah `claude --resume` ile incelenebilir)
    var oturum: String? = nil
}

/// Sabah raporundaki tek madde
struct GeceOnerisi: Codable, Identifiable, Hashable {
    enum Tur: String, Codable, CaseIterable {
        case gorev, eksik, iyilestirme, sorgu, arastirma
        var ad: String {
            switch self {
            case .gorev: "Verdiğin görev"
            case .eksik: "Eksikler"
            case .iyilestirme: "Denenen iyileştirmeler"
            case .sorgu: "Sorguladığım kararlar"
            case .arastirma: "Araştırma notları"
            }
        }
    }
    enum Karar: String, Codable { case uygulandi = "uygulandı", reddedildi }

    var id: String
    var tur: Tur
    var proje: String
    var baslik: String
    var aciklama: String
    var kanit: String? = nil
    /// yüksek | orta | düşük
    var onem: String = "orta"
    /// Yaması olan işin kimliği: "Uygula" bu işin yamasını gerçek projeye uygular
    var isId: String? = nil
    var karar: Karar? = nil
    var kararNotu: String? = nil
}

struct GeceRaporu: Codable, Hashable {
    var ozet: String
    var oneriler: [GeceOnerisi]
}

/// Bir gecenin tamamı (~/.macasistan/gece/<id>/calisma.json)
struct GeceCalismasi: Codable, Identifiable, Hashable {
    enum Durum: String, Codable {
        case hazirlaniyor = "hazırlanıyor", planlaniyor = "planlanıyor", calisiyor = "çalışıyor"
        case raporYaziliyor = "rapor yazılıyor", bitti, durduruldu, hata
        var aktif: Bool { ![.bitti, .durduruldu, .hata].contains(self) }
    }

    var id: String
    var baslangic: Date
    /// Sabah saati: işler bundan önce biter, rapor bildirimi bu saatte gelir
    var sabah: Date
    var bitti: Date? = nil
    var gorev: String? = nil
    var projeler: [String]
    /// Gecelik bütçe (API eşdeğeri USD) ve harcanan
    var butce: Double
    var harcanan: Double = 0
    var token: Int = 0
    var durum: Durum = .hazirlaniyor
    var not: String? = nil
    var isler: [GeceIsi] = []
    var rapor: GeceRaporu? = nil
    var bildirildi: Bool = false
    /// Abonelik kullanımı (0-1): 5 saatlik pencere ve haftalık; işçilerin akışındaki rate_limit_event'ten
    var kullanim5s: Double? = nil
    var kullanimHafta: Double? = nil
    /// Bütçe: her 5 saatlik oturumun en fazla bu kadarı (0-1). Dolar (butce) yalnız işçi başına güvenlik tavanı.
    var oturumSiniri: Double? = nil
    /// Gecenin toplam harcadığı oturum payı (1 = bir tam 5 saatlik oturum); oturum yenilendikçe birikir
    var geceKullanimi: Double? = nil
    /// Şu anki oturumda gece başladığında (ya da oturum yenilenince) ölçülen kullanım
    var pencereBaslangici: Double? = nil
    var pencereSifirlanma: Date? = nil
    /// "Özetle ve Arşivle": arşivlenme anı ve gecenin kısa özeti (kopyalar silinir; rapor, yamalar, günlük kalır)
    var arsivlendi: Date? = nil
    var arsivOzeti: String? = nil

    var aktif: Bool { durum.aktif }

    /// Gecenin şu anki 5 saatlik oturumda harcadığı pay
    var buOturumda: Double { max(0, (kullanim5s ?? 0) - (pencereBaslangici ?? kullanim5s ?? 0)) }

    /// "≈%12 oturum": gecenin toplam kullandığı 5 saatlik oturum payı
    var kullanimMetni: String { geceKullanimi.map { "≈\(oturumYuzdesi($0)) oturum" } ?? "oturum payı ölçülmedi" }

    /// Şu anki oturum: gecenin bu oturumdaki payı / sınır, oturumun toplam doluluğu ve yenilenme saati
    var oturumMetni: String? {
        guard let bes = kullanim5s else { return nil }
        var m = "Bu oturumda \(oturumYuzdesi(buOturumda)) / \(oturumYuzdesi(oturumSiniri ?? 0.5)) · oturum \(oturumYuzdesi(bes)) dolu"
        if let r = pencereSifirlanma {
            let b = DateFormatter(); b.dateFormat = "HH:mm"
            m += ", \(b.string(from: r))'de yenilenir"
        }
        return m
    }

    /// Bir işin maliyetinin oturum payı karşılığı (gecenin ölçülen toplamıyla orantılanır; yaklaşık)
    func oturumPayi(_ maliyet: Double) -> Double? {
        guard harcanan > 0.05, let g = geceKullanimi, g > 0 else { return nil }
        return maliyet / harcanan * g
    }
}

/// Oturum payını "%2", "%0,4" biçiminde yazar
func oturumYuzdesi(_ d: Double) -> String {
    let y = d * 100
    let ondalik = (y * 10).rounded() / 10
    if y >= 10 || ondalik == ondalik.rounded() { return "%\(Int(y.rounded()))" }
    return "%" + String(format: "%.1f", ondalik).replacingOccurrences(of: ".", with: ",")
}

/// Gece günlüğünün bir satırı: ne zaman, hangi iş (nil = yönetici), tek cümle
struct GeceOlayi: Codable, Identifiable, Hashable {
    var id = UUID()
    var zaman: Date
    var isId: String?
    var metin: String
}

/// Sohbette "bunu gece ajanına verelim" denince oluşan görev önerisi (Gece sayfasında; işleme alınır ya da kaldırılır)
struct GeceGorevOnerisi: Codable, Identifiable, Hashable {
    var id = UUID()
    var proje: String?
    var baslik: String
    /// Gece işçisine verilecek, tek başına anlaşılır görev metni
    var metin: String
    var olusturma: Date = .now
    /// Bir sonraki gece görev olarak işlenecek (çalışan gece yoksa "İşleme al" bunu işaretler)
    var secili: Bool = false
}
