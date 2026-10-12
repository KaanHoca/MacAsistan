import Foundation
import SQLite3

/// Ham olayların SQLite deposu. Tek seri kuyrukta çalışır.
final class EventStore {
    private var db: OpaquePointer?
    private let q = DispatchQueue(label: "macasistan.db")
    private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init() {
        sqlite3_open(Paths.db.path, &db)
        exec("PRAGMA journal_mode=WAL;")
        exec("""
        CREATE TABLE IF NOT EXISTS olaylar(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          ts REAL NOT NULL, kaynak TEXT NOT NULL, tur TEXT NOT NULL,
          proje TEXT, uygulama TEXT, baslik TEXT, detay TEXT, sure REAL);
        CREATE INDEX IF NOT EXISTS olaylar_ts ON olaylar(ts);
        CREATE INDEX IF NOT EXISTS olaylar_proje_ts ON olaylar(proje, ts);
        """)
    }

    private func exec(_ sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    func ekle(_ o: Olay) {
        q.async { [self] in
            var st: OpaquePointer?
            let sql = "INSERT INTO olaylar(ts,kaynak,tur,proje,uygulama,baslik,detay,sure) VALUES(?,?,?,?,?,?,?,?)"
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return }
            sqlite3_bind_double(st, 1, o.ts.timeIntervalSince1970)
            bind(st, 2, o.kaynak.rawValue)
            bind(st, 3, o.tur)
            bind(st, 4, o.proje)
            bind(st, 5, o.uygulama)
            bind(st, 6, o.baslik)
            bind(st, 7, o.detay)
            if let s = o.sure { sqlite3_bind_double(st, 8, s) } else { sqlite3_bind_null(st, 8) }
            sqlite3_step(st)
            sqlite3_finalize(st)
        }
    }

    private func bind(_ st: OpaquePointer?, _ i: Int32, _ s: String?) {
        if let s { sqlite3_bind_text(st, i, s, -1, SQLITE_TRANSIENT) } else { sqlite3_bind_null(st, i) }
    }

    func olaylar(since: Date, limit: Int = 2000) -> [Olay] {
        q.sync {
            var sonuc: [Olay] = []
            var st: OpaquePointer?
            let sql = "SELECT ts,kaynak,tur,proje,uygulama,baslik,detay,sure FROM olaylar WHERE ts >= ? ORDER BY ts DESC LIMIT ?"
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_double(st, 1, since.timeIntervalSince1970)
            sqlite3_bind_int(st, 2, Int32(limit))
            while sqlite3_step(st) == SQLITE_ROW {
                func txt(_ i: Int32) -> String? {
                    sqlite3_column_type(st, i) == SQLITE_NULL ? nil : String(cString: sqlite3_column_text(st, i))
                }
                sonuc.append(Olay(
                    ts: Date(timeIntervalSince1970: sqlite3_column_double(st, 0)),
                    kaynak: Olay.Kaynak(rawValue: txt(1) ?? "") ?? .sistem,
                    tur: txt(2) ?? "",
                    proje: txt(3), uygulama: txt(4), baslik: txt(5), detay: txt(6),
                    sure: sqlite3_column_type(st, 7) == SQLITE_NULL ? nil : sqlite3_column_double(st, 7)))
            }
            sqlite3_finalize(st)
            return sonuc.reversed()
        }
    }

    /// Projede `once` tarihinden önceki son hareket (odak, dosya, istek…)
    func sonAktivite(proje: String, once: Date) -> Date? {
        q.sync {
            var st: OpaquePointer?
            let sql = "SELECT MAX(ts) FROM olaylar WHERE proje = ? AND ts < ? AND kaynak IN ('uygulama','proje','claude')"
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(st) }
            bind(st, 1, proje)
            sqlite3_bind_double(st, 2, once.timeIntervalSince1970)
            guard sqlite3_step(st) == SQLITE_ROW, sqlite3_column_type(st, 0) != SQLITE_NULL else { return nil }
            return Date(timeIntervalSince1970: sqlite3_column_double(st, 0))
        }
    }

    /// Bir projenin son olayları (tür filtresiyle), eskiden yeniye
    func projeOlaylari(_ proje: String, turler: [String], limit: Int = 20) -> [Olay] {
        q.sync {
            var sonuc: [Olay] = []
            var st: OpaquePointer?
            let yer = turler.map { _ in "?" }.joined(separator: ",")
            let sql = "SELECT ts,tur,baslik,detay,sure,uygulama FROM olaylar WHERE proje = ? AND tur IN (\(yer)) ORDER BY ts DESC LIMIT ?"
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(st) }
            bind(st, 1, proje)
            for (i, t) in turler.enumerated() { bind(st, Int32(i + 2), t) }
            sqlite3_bind_int(st, Int32(turler.count + 2), Int32(limit))
            while sqlite3_step(st) == SQLITE_ROW {
                func txt(_ i: Int32) -> String? {
                    sqlite3_column_type(st, i) == SQLITE_NULL ? nil : String(cString: sqlite3_column_text(st, i))
                }
                sonuc.append(Olay(ts: Date(timeIntervalSince1970: sqlite3_column_double(st, 0)), kaynak: .sistem,
                                  tur: txt(1) ?? "", proje: proje, uygulama: txt(5), baslik: txt(2), detay: txt(3),
                                  sure: sqlite3_column_type(st, 4) == SQLITE_NULL ? nil : sqlite3_column_double(st, 4)))
            }
            return sonuc.reversed()
        }
    }

    /// Son `gun` gün içinde hareket görülen projeler
    func aktifProjeler(gun: Double) -> Set<String> {
        q.sync {
            var s = Set<String>()
            var st: OpaquePointer?
            let sql = "SELECT DISTINCT proje FROM olaylar WHERE proje IS NOT NULL AND ts >= ? AND kaynak IN ('uygulama','proje','claude')"
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return s }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_double(st, 1, Date.now.addingTimeInterval(-gun * 86400).timeIntervalSince1970)
            while sqlite3_step(st) == SQLITE_ROW { s.insert(String(cString: sqlite3_column_text(st, 0))) }
            return s
        }
    }

    /// Bugün projelere göre odak süresi (dakika), çoktan aza.
    func bugunProjeSureleri() -> [(String, Int)] {
        let basla = Calendar.current.startOfDay(for: .now)
        // Binlerce satırı belleğe çekmek yerine toplamı SQLite'a yaptır (ana thread'den sık çağrılıyor)
        return q.sync {
            var sonuc: [(String, Int)] = []
            var st: OpaquePointer?
            let sql = """
            SELECT proje, SUM(sure) FROM olaylar
            WHERE tur = 'odak' AND ts >= ? AND proje IS NOT NULL AND sure IS NOT NULL
            GROUP BY proje ORDER BY 2 DESC
            """
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_double(st, 1, basla.timeIntervalSince1970)
            while sqlite3_step(st) == SQLITE_ROW {
                guard let c = sqlite3_column_text(st, 0) else { continue }
                let dk = Int(sqlite3_column_double(st, 1) / 60)
                if dk > 0 { sonuc.append((String(cString: c), dk)) }
            }
            sqlite3_finalize(st)
            return sonuc
        }
    }

    /// Son `gun` günün (bugün dahil) toplam odak süresi, eskiden yeniye; olaysız günler 0
    func gunlukOdak(gun: Int) -> [(Date, Int)] {
        let takvim = Calendar.current
        let bugun = takvim.startOfDay(for: .now)
        guard let ilk = takvim.date(byAdding: .day, value: -(gun - 1), to: bugun) else { return [] }
        var toplam: [String: Int] = [:]
        q.sync {
            var st: OpaquePointer?
            let sql = """
            SELECT date(ts, 'unixepoch', 'localtime'), SUM(sure) FROM olaylar
            WHERE tur = 'odak' AND ts >= ? AND sure IS NOT NULL GROUP BY 1
            """
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return }
            sqlite3_bind_double(st, 1, ilk.timeIntervalSince1970)
            while sqlite3_step(st) == SQLITE_ROW {
                guard let c = sqlite3_column_text(st, 0) else { continue }
                toplam[String(cString: c)] = Int(sqlite3_column_double(st, 1) / 60)
            }
            sqlite3_finalize(st)
        }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return (0..<gun).compactMap { i in
            takvim.date(byAdding: .day, value: i, to: ilk).map { ($0, toplam[f.string(from: $0)] ?? 0) }
        }
    }
}
