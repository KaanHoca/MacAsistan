import Foundation

/// Uygulama ile widget arasında App Group üzerinden paylaşılan anlık durum.
struct WidgetSnapshot: Codable, Equatable {
    var guncellendi: Date = .now
    /// Şu an ne yapıldığı: "Xcode · Earmonia"
    var simdi: String = "Henüz gözlem yok"
    /// Şu anki etkinliğin başladığı an (widget süreyi kendisi canlı sayar)
    var simdiBaslangic: Date?
    /// Aktif (çalışan) Claude Code oturumu sayısı
    var claudeOturum: Int = 0
    /// Son Claude Code isteğinin kısa hâli
    var sonIstek: String?
    /// Asistanın kısa yorumu
    var asistanNotu: String?
    /// Cevap bekleyen kart sayısı (ertelenenler hariç)
    var bekleyen: Int = 0
    /// En üstteki bekleyen kart (widget'tan Yaptım/Ertele)
    var ustKart: KartOzet?
    /// Bugünün açık görevleri
    var gorevler: [GorevOzet] = []
    /// Bugün projelere göre odak süresi (dakika)
    var bugunProjeler: [ProjeSure] = []
    /// Gözlem duraklatıldıysa bitiş anı
    var duraklatildi: Date?
    var beyin: BeyinDurumu = .bilinmiyor
    var beyinNotu: String?
    /// Bekçinin acil bulgu sayısı
    var bekciAcil: Int = 0

    struct ProjeSure: Codable, Equatable, Hashable {
        var ad: String
        var dakika: Int
    }

    struct GorevOzet: Codable, Equatable, Hashable, Identifiable {
        var id: String
        var baslik: String
        var saat: String?
        var tamam: Bool = false
    }

    struct KartOzet: Codable, Equatable {
        var id: String
        var tur: String        // soru, oneri, gorev, bilgi
        var baslik: String
        var proje: String?
    }

    enum BeyinDurumu: String, Codable { case iyi, uyari, hata, bilinmiyor }

    /// Saati gelmemiş ilk görev
    var siradakiSaatli: GorevOzet? {
        gorevler.filter { !$0.tamam && $0.saat != nil }.sorted { ($0.saat ?? "") < ($1.saat ?? "") }.first
    }
}

/// Widget butonlarının uygulamaya ilettiği komut (App Group'taki komutlar/ klasörüne yazılır).
struct WidgetKomutu: Codable {
    enum Tur: String, Codable { case gorevDegistir, kartYaptim, kartErtele, duraklat, devam }
    var tur: Tur
    var id: String?
    var dakika: Int?
    var ts: Date = .now
}

enum SharedStore {
    static let appGroup = "SFHA5C9GZS.com.recepkaancaglar.macasistan"
    static let widgetKind = "MacAsistanWidget"

    static var kok: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }
    static var snapshotURL: URL? { kok?.appendingPathComponent("snapshot.json") }
    static var komutlarURL: URL? { kok?.appendingPathComponent("komutlar") }

    private static var dec: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
    private static var enc: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }

    static func load() -> WidgetSnapshot? {
        guard let url = snapshotURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? dec.decode(WidgetSnapshot.self, from: data)
    }

    static func save(_ snap: WidgetSnapshot) {
        guard let url = snapshotURL, let data = try? enc.encode(snap) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func komutGonder(_ k: WidgetKomutu) {
        guard let dir = komutlarURL, let data = try? enc.encode(k) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: dir.appendingPathComponent("\(Int(Date.now.timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(6)).json"),
                        options: .atomic)
    }

    /// Bekleyen komutları okur ve siler (uygulama tarafı)
    static func komutlariAl() -> [WidgetKomutu] {
        guard let dir = komutlarURL,
              let dosyalar = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return dosyalar.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            defer { try? FileManager.default.removeItem(at: url) }
            return (try? Data(contentsOf: url)).flatMap { try? dec.decode(WidgetKomutu.self, from: $0) }
        }
    }
}
