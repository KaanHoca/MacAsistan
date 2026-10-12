import Foundation

/// "Nerede kalmıştım?" (projeye dönüş) ve günün brifingi.
enum Brifing {
    static let sema = """
    {"type":"object","properties":{
      "baslik":{"type":"string","description":"Kısa başlık, en fazla 8 kelime"},
      "metin":{"type":"string","description":"Markdown madde listesi; her madde tek satır, en fazla 7 madde"}
    },"required":["baslik","metin"]}
    """

    struct Sonuc { var baslik: String; var metin: String }

    /// ~/.macasistan/bin/proje-durumu.sh çıktısı (salt okunur git özeti)
    static func projeDurumu(_ proje: String) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Paths.projeDurumuBetigi.path, proje]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "(okunamadı)" }
        let veri = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: veri, encoding: .utf8) ?? ""
    }

    /// DEVLOG.md'de projenin en son bölümü (dosya yeniden eskiye sıralı)
    static func devlogBolumu(_ proje: String) -> String? {
        let metin = Memory.oku(Paths.projeler.appendingPathComponent("DEVLOG.md"))
        let satirlar = metin.components(separatedBy: "\n")
        guard let i = satirlar.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "### \(proje)" }) else { return nil }
        let tarih = satirlar[..<i].last(where: { $0.hasPrefix("## ") }) ?? ""
        var govde: [String] = []
        for s in satirlar[(i + 1)...] {
            if s.hasPrefix("### ") || s.hasPrefix("## ") { break }
            govde.append(s)
        }
        let sonuc = (tarih + "\n" + govde.joined(separator: "\n")).trimmingCharacters(in: .whitespacesAndNewlines)
        return String(sonuc.prefix(2500))
    }

    static func donusIstemi(proje: String, uzaklik: TimeInterval?, olaylar: [Olay]) -> String {
        let sure: String = {
            guard let u = uzaklik else { return "uzun zamandır (asistan bu projede seni ilk kez görüyor)" }
            let gun = Int(u / 86400)
            return gun >= 1 ? "\(gun) gün" : "\(Int(u / 3600)) saat"
        }()
        let gecmis = Brain.olayOzeti(olaylar)
        return """
        Kullanıcı \(sure) aradan sonra **\(proje)** projesine döndü. Ona "nerede kalmıştın" notu hazırla.

        ## Git durumu
        \(projeDurumu(proje))

        ## Bu projedeki son Claude Code istekleri, yanıtlar ve odaklar
        \(gecmis.isEmpty ? "(kayıt yok)" : gecmis)

        ## Devlog'daki son kayıt
        \(devlogBolumu(proje) ?? "(yok)")

        ## Kullanıcı hakkında bildiklerin
        \(Memory.son(Paths.ogrenilenler, 4000))

        ---
        Kısa ve somut yaz, kullanıcıya hitap et ("…üzerinde çalışıyordun"). Şunları kapsa (varsa):
        en son ne yapıyordu, yarım kalan ya da commit edilmemiş iş, push edilmemiş commit, sıradaki muhtemel adım.
        Bilmediğin şeyi uydurma. Başlık örneği: "Earmonia — gemi süslerinde kalmıştın".
        """
    }

    static func gunIstemi(dunGunlugu: String, gorevler: [Gorev], mailOzeti: String?, bekci: [GitBekci.Bulgu],
                          bekleyenKart: Int, projeSureleri: [(String, Int)]) -> String {
        let bugunGorev = gorevler.filter { g in
            !g.tamamBugun && (g.tekrar == "gunluk" || g.tarih == nil || g.tarih! <= Tarih.bugun)
        }
        return """
        Şu an: \(Tarih.uzun.string(from: .now)). Kullanıcı güne başlıyor; ona kısa bir günaydın brifingi hazırla.

        ## Önceki çalışma gününün günlüğü
        \(dunGunlugu.isEmpty ? "(yok)" : String(dunGunlugu.suffix(5000)))

        ## Son günlerde projelere harcanan süre (dakika)
        \(projeSureleri.isEmpty ? "(veri yok)" : projeSureleri.prefix(6).map { "- \($0.0): \($0.1) dk" }.joined(separator: "\n"))

        ## Bugünün yapılacakları
        \(Brain.gorevMetni(bugunGorev))

        ## Gelen kutusu
        \(mailOzeti ?? "(Mail kapalı ya da izlenmiyor)")

        ## Proje bekçisinin bulguları
        \(GitBekci.ozet(bekci))

        ## Cevap bekleyen soru/öneri sayısı: \(bekleyenKart)

        ## Devlog'un son çıktısı
        \(Memory.son(Paths.sonDevlog, 2000))

        ---
        En fazla 7 madde: dün nerede kaldı (1-2 madde), bugün öne çıkanlar (saatli görevler, cevap bekleyen GERÇEK mailler),
        dikkat isteyen tek-iki bekçi bulgusu (en acil olanlar). Bülten/otomatik mailleri anma.
        Sıcak ama kısa ol; başlık "Günaydın" ile başlasın.
        """
    }

    static func uret(_ istek: String, model: String) async throws -> Sonuc {
        let s = try await ClaudeRunner.calistir(istek: istek, sistem: Brain.kisilik, model: model, sema: sema, zamanAsimi: 180)
        guard let j = s.yapisal, let b = j["baslik"] as? String, let m = j["metin"] as? String, !m.isEmpty else {
            throw ClaudeRunner.Hata.basarisiz("brifing üretilemedi")
        }
        return Sonuc(baslik: b, metin: m)
    }
}
