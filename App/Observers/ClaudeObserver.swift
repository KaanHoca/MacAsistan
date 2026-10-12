import Foundation

/// Claude Code hook'larının ~/.macasistan/inbox'a bıraktığı olay dosyalarını okur.
final class ClaudeObserver {
    struct Oturum {
        var id: String
        var cwd: String
        var proje: String?
        var sonIstek: String?
        var sonAktivite: Date
        var calisiyor: Bool
        var sonYanit: String? = nil
    }

    var onOlay: ((Olay) -> Void)?
    var onDegisim: (() -> Void)?
    /// Claude Code kullanıcıdan bir şey bekliyor (session_id, notification_type, mesaj)
    var onBildirim: ((String, String, String) -> Void)?
    private(set) var oturumlar: [String: Oturum] = [:]
    private var timer: Timer?
    private let katalog: ProjectCatalog

    init(katalog: ProjectCatalog) { self.katalog = katalog }

    /// Son 1 saatte hareketi olan açık oturumlar
    var acikOturumlar: [Oturum] {
        oturumlar.values.filter { Date.now.timeIntervalSince($0.sonAktivite) < 3600 }
            .sorted { $0.sonAktivite > $1.sonAktivite }
    }

    func baslat() {
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.tara() }
        tara()
    }

    private func tara() {
        let fm = FileManager.default
        guard let dosyalar = try? fm.contentsOfDirectory(at: Paths.inbox, includingPropertiesForKeys: nil)
            .filter({ $0.pathExtension == "json" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }),
            !dosyalar.isEmpty else { return }
        for url in dosyalar {
            if let veri = try? Data(contentsOf: url),
               let json = try? JSONSerialization.jsonObject(with: veri) as? [String: Any] {
                isle(json, ts: zaman(url))
            }
            try? fm.removeItem(at: url)
        }
        onDegisim?()
    }

    /// Dosya adı "<epoch>-<rastgele>.json"
    private func zaman(_ url: URL) -> Date {
        let s = url.deletingPathExtension().lastPathComponent.split(separator: "-").first.map(String.init) ?? ""
        return Double(s).map { Date(timeIntervalSince1970: $0) } ?? .now
    }

    private func isle(_ j: [String: Any], ts: Date) {
        let olay = j["hook_event_name"] as? String ?? ""
        let sid = j["session_id"] as? String ?? "?"
        let cwd = j["cwd"] as? String ?? ""
        let proje = katalog.proje(yol: cwd + "/") ?? (cwd as NSString).lastPathComponent
        var o = oturumlar[sid] ?? Oturum(id: sid, cwd: cwd, proje: proje, sonAktivite: ts, calisiyor: false)
        o.sonAktivite = ts

        switch olay {
        case "SessionStart":
            onOlay?(Olay(ts: ts, kaynak: .claude, tur: "oturum-basladi", proje: proje, detay: cwd))
        case "UserPromptSubmit":
            let istek = (j["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            o.sonIstek = istek
            o.calisiyor = true
            onOlay?(Olay(ts: ts, kaynak: .claude, tur: "istek", proje: proje,
                         baslik: String(istek.prefix(120)), detay: String(istek.prefix(3000))))
        case "Stop":
            o.calisiyor = false
            let yanit = (j["transcript_path"] as? String).flatMap(Self.sonYanit) ?? ""
            o.sonYanit = yanit
            onOlay?(Olay(ts: ts, kaynak: .claude, tur: "yanit", proje: proje,
                         baslik: String(yanit.prefix(120)), detay: String(yanit.prefix(1500))))
        case "Notification":
            onBildirim?(sid, j["notification_type"] as? String ?? "", j["message"] as? String ?? "")
        case "SessionEnd":
            oturumlar[sid] = nil
            onOlay?(Olay(ts: ts, kaynak: .claude, tur: "oturum-bitti", proje: proje))
            return
        default:
            break
        }
        oturumlar[sid] = o
    }

    /// Transcript'in sonundaki asistan metnini okur (dosyanın yalnız son ~64 KB'ı).
    static func sonYanit(_ yol: String) -> String? {
        guard let h = FileHandle(forReadingAtPath: yol) else { return nil }
        defer { try? h.close() }
        let boyut = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: boyut > 65536 ? boyut - 65536 : 0)
        guard let veri = try? h.readToEnd(), let metin = String(data: veri, encoding: .utf8) else { return nil }
        for satir in metin.split(separator: "\n").reversed() {
            guard let d = satir.data(using: .utf8),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  j["type"] as? String == "assistant",
                  let msg = j["message"] as? [String: Any],
                  let icerik = msg["content"] as? [[String: Any]] else { continue }
            let metinler = icerik.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            if !metinler.isEmpty { return metinler.joined(separator: "\n") }
        }
        return nil
    }
}
