import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// iPhone kilit ekranı / Dynamic Island'daki "Claude Code çalışıyor" canlı kartı (Live Activity).
/// Mac bu yapının JSON'unu APNs ile gönderir (başlat, güncelle, bitir); telefondaki uygulama açık olmasa da çalışır.
struct ClaudeAktiviteAttributes: Codable, Hashable {
    var macAdi: String

    struct ContentState: Codable, Hashable {
        var isler: [Is]
        /// Kartın son güncellenme anı (1970'ten saniye; Date'in JSON biçimi taraflar arasında karışmasın diye)
        var guncellendi: Double

        var calisan: Int { isler.filter { $0.durum == Is.calisiyor }.count }
        var izinBekleyen: Is? { isler.first { $0.durum == Is.izin } }
    }

    struct Is: Codable, Hashable, Identifiable {
        static let calisiyor = "çalışıyor", izin = "izin bekliyor", sirasende = "sıra sende"
        var id: String              // terminal oturumu
        var ad: String              // proje
        var durum: String
        var istek: String           // kısaltılmış
        var baslangic: Double       // 1970'ten saniye
        var soruId: String? = nil   // izin bekliyorsa
        var ayrinti: String? = nil  // izin istenen komut (kısaltılmış)
    }
}

#if canImport(ActivityKit) && os(iOS)
extension ClaudeAktiviteAttributes: ActivityAttributes {}
#endif
