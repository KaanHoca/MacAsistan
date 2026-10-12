import AppKit

/// Onaylanan aksiyonları yürütür. Claude Code işi, kontrol sende kalsın diye MacAsistan'ın içindeki
/// terminal penceresinde etkileşimli olarak başlar; bitince hook'lar üzerinden asistana haber verir.
@MainActor
enum Aksiyon {
    static func claudeBaslat(proje: String?, istek: String) {
        var dizin = Paths.projeler
        if let proje {
            let aday = Paths.projeler.appendingPathComponent(proje)
            if FileManager.default.fileExists(atPath: aday.path) { dizin = aday }
        }
        TerminalYonetici.shared.baslat(dizin: dizin, proje: proje, istek: istek)
    }

    /// Kabuk için tek tırnaklı güvenli alıntı
    static func tirnak(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
