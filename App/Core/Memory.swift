import Foundation

/// Asistanın kalıcı hafızası: senin yazdığın "ben.md", asistanın öğrendikleri, günlükler, cevaplar.
/// Hepsi ~/.macasistan/hafiza altında düz Markdown; sen de okuyup düzeltebilirsin.
enum Memory {
    static func oku(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    static func yaz(_ url: URL, _ metin: String) {
        try? metin.write(to: url, atomically: true, encoding: .utf8)
    }

    static func ekle(_ url: URL, _ metin: String) {
        let eski = oku(url)
        yaz(url, eski + (eski.isEmpty || eski.hasSuffix("\n") ? "" : "\n") + metin + "\n")
    }

    /// Dosyanın son `n` karakteri (bağlamı kısa tutmak için)
    static func son(_ url: URL, _ n: Int) -> String {
        let m = oku(url)
        return m.count > n ? "…\n" + String(m.suffix(n)) : m
    }

    static var gunlukBugun: URL {
        Paths.gunluk.appendingPathComponent("\(Tarih.bugun).md")
    }

    static func hazirla() {
        if !FileManager.default.fileExists(atPath: Paths.ogrenilenler.path) {
            yaz(Paths.ogrenilenler, """
            # Öğrendiklerim
            Asistanın gözlemlerden ve sohbetlerden çıkardığı kalıplar. İstediğin satırı silebilir ya da düzeltebilirsin.

            """)
        }
        if !FileManager.default.fileExists(atPath: Paths.cevaplar.path) {
            yaz(Paths.cevaplar, "# Sorular ve cevapların\n\n")
        }
    }

    static func ogrenilenEkle(_ maddeler: [String]) {
        let temiz = maddeler.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !temiz.isEmpty else { return }
        ekle(Paths.ogrenilenler, temiz.map { "- \($0) _(\(Tarih.bugun))_" }.joined(separator: "\n"))
    }

    static func gunlugeEkle(_ not: String) {
        let url = gunlukBugun
        if !FileManager.default.fileExists(atPath: url.path) {
            yaz(url, "# \(Tarih.uzun.string(from: .now).components(separatedBy: " ").prefix(4).joined(separator: " "))\n\n")
        }
        ekle(url, "## \(Tarih.saat.string(from: .now))\n\(not)\n")
    }

    static func cevapKaydet(soru: String, cevap: String) {
        ekle(Paths.cevaplar, "- **S (\(Tarih.bugun)):** \(soru)\n  **C:** \(cevap)")
    }
}
