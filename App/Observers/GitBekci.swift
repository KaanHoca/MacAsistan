import Foundation

/// ~/Desktop/Projeler'deki projeleri git açısından denetler (yalnız okuma).
/// - Gizli anahtar/ortam dosyası git'e girmiş mi, ya da korumasız mı (her projede)
/// - Push edilmemiş commit (her projede)
/// - Uzun süredir commit edilmemiş değişiklik, uzak depo/git yokluğu (yalnız aktif projelerde)
enum GitBekci {
    struct Bulgu: Codable, Equatable {
        enum Tur: String, Codable { case sirIzleniyor, sirKorumasiz, pushsuz, commitsiz, uzakYok, gitYok }
        var anahtar: String
        var tur: Tur
        var proje: String
        var baslik: String
        var aciklama: String
        var claudeIstek: String?
        /// Öncelik: 0 = acil (gizli anahtar), 1 = önemli, 2 = bilgi
        var oncelik: Int
    }

    private static let sirDeseni = try! NSRegularExpression(
        pattern: #"(^|/)(\.env(\.[A-Za-z0-9_-]+)?|[^/]*\.(pem|p8|p12|key|keystore|jks)|id_(rsa|ed25519|ecdsa)|credentials\.json|service[-_]?account[^/]*\.json|GoogleService-Info\.plist)$"#)
    private static let zararsiz = try! NSRegularExpression(pattern: #"(example|sample|template|\.pub$|test)"#, options: .caseInsensitive)

    static func git(_ dizin: URL, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dizin.path] + args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let veri = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(data: veri, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sirMi(_ yol: String) -> Bool {
        let r = NSRange(yol.startIndex..., in: yol)
        return sirDeseni.firstMatch(in: yol, range: r) != nil && zararsiz.firstMatch(in: yol, range: r) == nil
    }

    private static func satirlar(_ s: String?) -> [String] {
        (s ?? "").split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    /// Git dışı bir klasörde son `gun` günde dosya değişmiş mi (hızlı, ilk eşleşmede durur)
    private static func yakindaDegisti(_ dizin: URL, gun: Int) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/find")
        p.arguments = [dizin.path, "-maxdepth", "4",
                       "(", "-name", "node_modules", "-o", "-name", ".*", "-o", "-name", "build", "-o", "-name", "DerivedData", ")",
                       "-prune", "-o", "-type", "f", "-mtime", "-\(gun)", "-print", "-quit"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        let veri = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return !veri.isEmpty
    }

    /// Bütün projeleri tarar. `aktifler`: son günlerde olay görülen projeler.
    static func tara(aktifler: Set<String>) -> [Bulgu] {
        let fm = FileManager.default
        let klasorler = ((try? fm.contentsOfDirectory(at: Paths.projeler, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true && !$0.lastPathComponent.hasPrefix(".") }
        var bulgular: [Bulgu] = []
        let simdi = Date.now

        for dizin in klasorler {
            let ad = dizin.lastPathComponent
            let gitVar = fm.fileExists(atPath: dizin.appendingPathComponent(".git").path)

            guard gitVar else {
                if aktifler.contains(ad) || yakindaDegisti(dizin, gun: 7) {
                    bulgular.append(Bulgu(
                        anahtar: "gitYok:\(ad)", tur: .gitYok, proje: ad,
                        baslik: "\(ad): git deposu yok",
                        aciklama: "Bu projede son günlerde çalışıyorsun ama sürüm geçmişi ve yedeği yok. Bir hata ya da disk arızasında iş kaybolabilir.",
                        claudeIstek: "Bu projede git deposu başlat: uygun bir .gitignore oluştur (build çıktıları, bağımlılıklar, .env ve anahtar dosyaları hariç), gizli bilgi içeren dosya olmadığından emin olduktan sonra ilk commit'i at. Uzak depo eklemeden önce bana sor.",
                        oncelik: 1))
                }
                continue
            }

            let sonCommit = git(dizin, ["log", "-1", "--format=%ct"]).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
            let aktif = aktifler.contains(ad) || (sonCommit.map { simdi.timeIntervalSince($0) < 14 * 86400 } ?? false)

            // 1) Gizli dosyalar git'e girmiş mi
            let izlenenSir = satirlar(git(dizin, ["ls-files"])).filter(sirMi)
            if !izlenenSir.isEmpty {
                let uzak = git(dizin, ["remote", "get-url", "origin"]) != nil
                bulgular.append(Bulgu(
                    anahtar: "sirIzleniyor:\(ad):\(izlenenSir.sorted().joined(separator: ","))", tur: .sirIzleniyor, proje: ad,
                    baslik: "\(ad): gizli anahtar/ortam dosyası git'te",
                    aciklama: "Şu dosyalar git tarafından izleniyor\(uzak ? " ve uzak depoya (GitHub vb.) gönderilmiş olabilir" : ""): "
                        + izlenenSir.prefix(8).joined(separator: ", ")
                        + ". Depo özel olsa bile bu anahtarları yenilemek (rotate) ve geçmişten temizlemek en güvenlisi.",
                    claudeIstek: "Şu dosyalar git'te izleniyor: \(izlenenSir.joined(separator: ", ")). İçeriklerini ekrana YAZDIRMADAN: 1) bunları git'ten çıkar (git rm --cached) ve .gitignore'a ekle, 2) hangi anahtarların yenilenmesi gerektiğini listele, 3) geçmişten temizleme seçeneklerini (git filter-repo vb.) açıkla ama push/force-push yapmadan önce bana sor.",
                    oncelik: 0))
            }

            // 2) Korumasız (ignore edilmemiş, izlenmeyen) gizli dosyalar — bir sonraki "git add ." ile girebilir
            let korumasiz = satirlar(git(dizin, ["ls-files", "--others", "--exclude-standard"])).filter(sirMi)
            if !korumasiz.isEmpty {
                bulgular.append(Bulgu(
                    anahtar: "sirKorumasiz:\(ad):\(korumasiz.sorted().joined(separator: ","))", tur: .sirKorumasiz, proje: ad,
                    baslik: "\(ad): gizli dosya .gitignore'da değil",
                    aciklama: "Şu dosyalar henüz commit edilmemiş ama .gitignore'da da yok; bir sonraki toplu commit'te depoya girebilir: "
                        + korumasiz.prefix(8).joined(separator: ", "),
                    claudeIstek: "Şu dosyaları .gitignore'a ekle (içeriklerini okumadan): \(korumasiz.joined(separator: ", "))",
                    oncelik: 0))
            }

            // 3) Push edilmemiş commit'ler (en eskisi 1 günden eskiyse)
            if let sayi = git(dizin, ["rev-list", "--count", "@{u}..HEAD"]).flatMap(Int.init), sayi > 0,
               let enEski = satirlar(git(dizin, ["log", "@{u}..HEAD", "--format=%ct"])).last.flatMap(Double.init),
               simdi.timeIntervalSince1970 - enEski > 86400 {
                let gun = Int((simdi.timeIntervalSince1970 - enEski) / 86400)
                bulgular.append(Bulgu(
                    anahtar: "pushsuz:\(ad)", tur: .pushsuz, proje: ad,
                    baslik: "\(ad): \(sayi) commit push edilmemiş",
                    aciklama: "En eskisi \(gun) gündür yalnız bu Mac'te duruyor. Disk arızasında bu commit'ler kaybolur.",
                    claudeIstek: "Push edilmemiş commit'leri kontrol et (git log @{u}..HEAD); gizli bilgi içeren dosya olmadığını doğrula ve uzak depoya push et. Çakışma ya da force-push gerekirse dur ve bana sor.",
                    oncelik: sayi >= 20 || gun >= 7 ? 0 : 1))
            }

            guard aktif else { continue }

            // 4) Uzak depo yok
            if satirlar(git(dizin, ["remote"])).isEmpty, sonCommit != nil {
                bulgular.append(Bulgu(
                    anahtar: "uzakYok:\(ad)", tur: .uzakYok, proje: ad,
                    baslik: "\(ad): uzak depo yok",
                    aciklama: "Aktif bir proje ama commit'ler yalnız bu Mac'te; GitHub gibi bir uzak depoya yedeklenmiyor.",
                    claudeIstek: nil,
                    oncelik: 1))
            }

            // 5) Uzun süredir commit edilmemiş değişiklik (son commit 3 günden eski ve değişiklik varsa)
            let degisen = satirlar(git(dizin, ["status", "--porcelain"]))
                .filter { !$0.hasSuffix(".xcuserstate") && !$0.contains("xcuserdata/") }
            if degisen.count >= 3, let s = sonCommit, simdi.timeIntervalSince(s) > 3 * 86400 {
                let gun = Int(simdi.timeIntervalSince(s) / 86400)
                bulgular.append(Bulgu(
                    anahtar: "commitsiz:\(ad)", tur: .commitsiz, proje: ad,
                    baslik: "\(ad): \(degisen.count) dosya \(gun) gündür commit edilmemiş",
                    aciklama: "Son commit \(gun) gün önce. Biriken değişiklikleri anlamlı parçalara bölüp commit etmek geri dönüşü kolaylaştırır.",
                    claudeIstek: "Commit edilmemiş değişiklikleri incele; gizli bilgi içeren dosya varsa dahil etme. Değişiklikleri mantıklı, küçük commit'lere bölerek Türkçe mesajlarla commit et. Push yapma.",
                    oncelik: degisen.count >= 30 ? 1 : 2))
            }
        }
        return bulgular.sorted { ($0.oncelik, $0.proje) < ($1.oncelik, $1.proje) }
    }

    static func ozet(_ bulgular: [Bulgu]) -> String {
        guard !bulgular.isEmpty else { return "(sorun yok)" }
        return bulgular.map { "- [\($0.oncelik == 0 ? "ACİL" : $0.oncelik == 1 ? "önemli" : "bilgi")] \($0.baslik)" }
            .joined(separator: "\n")
    }
}
