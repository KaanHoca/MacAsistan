import AppKit

/// Onaylanan aksiyonları yürütür. Claude Code işi, kontrol sende kalsın diye görünür bir Terminal penceresinde başlar.
enum Aksiyon {
    static func claudeBaslat(proje: String?, istek: String) {
        var dizin = Paths.projeler
        if let proje {
            let aday = Paths.projeler.appendingPathComponent(proje)
            if FileManager.default.fileExists(atPath: aday.path) { dizin = aday }
        }
        let script = """
        #!/bin/zsh -l
        cd \(tirnak(dizin.path))
        echo "MacAsistan → Claude Code (\(dizin.lastPathComponent))"
        claude \(tirnak(istek))
        """
        let url = Paths.aksiyonlar.appendingPathComponent("aksiyon-\(Int(Date.now.timeIntervalSince1970)).command")
        try? script.write(to: url, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        NSWorkspace.shared.open(url)
    }

    /// Kabuk için tek tırnaklı güvenli alıntı
    static func tirnak(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
