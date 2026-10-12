import Foundation

/// Açılışta, son kontrolden bu yana macOS'un yazdığı MacAsistan çökme raporlarını bulur;
/// okunur bir özetini ~/.macasistan/cokmeler'e kaydeder ve kısa özetleri döndürür.
enum CokmeBekcisi {
    static let klasor = Paths.root.appendingPathComponent("cokmeler")
    private static let raporlar = Paths.home.appendingPathComponent("Library/Logs/DiagnosticReports")
    private static let anahtar = "sonCokmeKontrolu"

    static func kontrol() -> [String] {
        let ud = UserDefaults.standard
        let simdi = Date.now
        defer { ud.set(simdi, forKey: anahtar) }
        // İlk çalıştırmada eski raporları geçmişe gömme: yalnız son 1 gün
        let son = ud.object(forKey: anahtar) as? Date ?? simdi.addingTimeInterval(-86_400)

        let fm = FileManager.default
        let dosyalar = (try? fm.contentsOfDirectory(at: raporlar, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let yeniler = dosyalar.filter {
            $0.lastPathComponent.hasPrefix("MacAsistan") && ["ips", "crash", "hang", "spin"].contains($0.pathExtension)
                && ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) > son
        }
        guard !yeniler.isEmpty else { return [] }
        try? fm.createDirectory(at: klasor, withIntermediateDirectories: true)

        return yeniler.prefix(3).map { url in
            let (kisa, uzun) = ozetle(url)
            let hedef = klasor.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".txt")
            try? (uzun + "\n\nAsıl rapor: \(url.path)\n").write(to: hedef, atomically: true, encoding: .utf8)
            return kisa
        }
    }

    /// .ips: ilk satır başlık JSON'u, kalanı gövde JSON'u
    private static func ozetle(_ url: URL) -> (String, String) {
        guard let metin = try? String(contentsOf: url, encoding: .utf8),
              let bol = metin.firstIndex(of: "\n"),
              let govde = try? JSONSerialization.jsonObject(with: Data(metin[metin.index(after: bol)...].utf8)) as? [String: Any]
        else { return ("• \(url.lastPathComponent)", "Rapor çözümlenemedi: \(url.lastPathComponent)") }

        let zaman = govde["captureTime"] as? String ?? ""
        let istisna = govde["exception"] as? [String: Any]
        let neden = (istisna?["message"] as? String) ?? [istisna?["type"] as? String, istisna?["signal"] as? String]
            .compactMap { $0 }.joined(separator: " / ")
        let sonlanma = (govde["termination"] as? [String: Any])?["indicator"] as? String ?? ""

        var cerceveler: [String] = []
        if let imajlar = govde["usedImages"] as? [[String: Any]],
           let threadler = govde["threads"] as? [[String: Any]],
           let ft = govde["faultingThread"] as? Int, threadler.indices.contains(ft) {
            for f in (threadler[ft]["frames"] as? [[String: Any]] ?? []).prefix(40) {
                let i = f["imageIndex"] as? Int ?? -1
                let imaj = imajlar.indices.contains(i) ? (imajlar[i]["name"] as? String ?? "?") : "?"
                var satir = "\(imaj)  \(f["symbol"] as? String ?? "?")"
                if let d = f["sourceFile"] as? String { satir += "  (\(d):\(f["sourceLine"] as? Int ?? 0))" }
                cerceveler.append(satir)
            }
        }
        // Kendi kodumuzdaki ilk çerçeve en çok işe yarayan ipucu
        let bizim = cerceveler.first { $0.hasPrefix("MacAsistan ") }
        var kisa = "• \(zaman.prefix(19)) — \(neden.isEmpty ? sonlanma : neden)"
        if let bizim { kisa += "\n  `\(bizim.dropFirst("MacAsistan  ".count).prefix(160))`" }
        let uzun = "Zaman: \(zaman)\nNeden: \(neden)\nSonlanma: \(sonlanma)\n\nÇöken thread:\n" + cerceveler.joined(separator: "\n")
        return (kisa, uzun)
    }
}
