import Foundation

/// Uygulama ile widget arasında App Group üzerinden paylaşılan anlık durum.
struct WidgetSnapshot: Codable, Equatable {
    var guncellendi: Date = .now
    /// Şu an ne yapıldığı: "Xcode · Earmonia"
    var simdi: String = "Henüz gözlem yok"
    /// Şu anki etkinliğin süresi (dakika)
    var simdiDakika: Int = 0
    /// Aktif Claude Code oturumu sayısı
    var claudeOturum: Int = 0
    /// Son Claude Code isteğinin kısa hâli
    var sonIstek: String?
    /// Asistanın kısa yorumu ("Earmonia'da gemi süsleri üzerinde yoğunlaşmışsın")
    var asistanNotu: String?
    /// Cevap bekleyen soru + öneri sayısı
    var bekleyen: Int = 0
    /// Bugünün açık görevleri (ilk birkaçı)
    var gorevler: [String] = []
    /// Bugün projelere göre odak süresi (dakika)
    var bugunProjeler: [ProjeSure] = []

    struct ProjeSure: Codable, Equatable, Hashable {
        var ad: String
        var dakika: Int
    }
}

enum SharedStore {
    static let appGroup = "SFHA5C9GZS.com.recepkaancaglar.macasistan"
    static let widgetKind = "MacAsistanWidget"

    static var snapshotURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("snapshot.json")
    }

    static func load() -> WidgetSnapshot? {
        guard let url = snapshotURL, let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(WidgetSnapshot.self, from: data)
    }

    static func save(_ snap: WidgetSnapshot) {
        guard let url = snapshotURL else { return }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(snap) { try? data.write(to: url, options: .atomic) }
    }
}
