import Foundation

/// ~/Desktop/Projeler altındaki proje adlarını bilir; yol ya da pencere başlığından proje çıkarır.
final class ProjectCatalog {
    private let kilit = NSLock()
    private var _adlar: [String] = []
    private var sonTarama = Date.distantPast
    var adlar: [String] { kilit.lock(); defer { kilit.unlock() }; return _adlar }

    func yenile() {
        kilit.lock()
        guard Date.now.timeIntervalSince(sonTarama) > 300 else { kilit.unlock(); return }
        sonTarama = .now
        kilit.unlock()
        let fm = FileManager.default
        let icerik = (try? fm.contentsOfDirectory(at: Paths.projeler, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        let yeni = icerik.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
            .filter { !$0.hasPrefix(".") }
            // Uzun adlar önce: "devoloria-crm" "devoloria"dan önce eşleşsin
            .sorted { $0.count > $1.count }
        kilit.lock(); _adlar = yeni; kilit.unlock()
    }

    /// Mutlak yoldan proje adı (Projeler'in ilk alt klasörü).
    func proje(yol: String) -> String? {
        let kok = Paths.projeler.path + "/"
        guard yol.hasPrefix(kok) else { return nil }
        let geri = yol.dropFirst(kok.count)
        guard let ilk = geri.split(separator: "/").first else { return nil }
        let ad = String(ilk)
        let liste = adlar
        return liste.contains(ad) || liste.isEmpty ? ad : nil
    }

    /// Pencere başlığında geçen proje adı.
    func proje(baslik: String) -> String? {
        yenile()
        let b = baslik.lowercased()
        return adlar.first { ad in
            ad.count >= 3 && b.contains(ad.lowercased())
        }
    }
}
