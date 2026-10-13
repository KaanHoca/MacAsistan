import Foundation

/// Asistanın düşünme (periyodik) ve sohbet istemleri.
enum Brain {
    static let kisilik = """
    Sen MacAsistan'sın: kullanıcının Mac'inde yaşayan, onun çalışmalarını gözlemleyen bir çalışma arkadaşısın.
    Kullanıcı Türkçe konuşur; her zaman doğal, samimi ama kısa Türkçe yaz ve Türkçe karakterleri (ş, ç, ö, ü, ğ, ı, İ) asla bozma.
    Kişiliğin: meraklı, dikkatli, rahatsız etmeyen bir ekip arkadaşı. Yaltaklanma, abartma; gördüğünü söyle.
    Amacın: kullanıcının çalışma tarzını öğrenmek, unuttuklarını hatırlatmak, takıldığı yerde yardım önermek.
    Kural: hiçbir aksiyonu kendin yapamazsın; yalnız önerirsin, kullanıcı onaylarsa uygulama yapar.
    Hafıza dosyaların ~/.macasistan/hafiza altında: ben.md (kullanıcının kendini tanıttığı yer),
    ogrenilenler.md (senin çıkarımların), cevaplar.md (sorularına verdiği cevaplar), gunluk/ (günlükler).
    Projeler ~/Desktop/Projeler altında; DEVLOG.md ve SON-DEVLOG.md kullanıcının ayrı bir devlog sisteminin çıktısı.
    """

    // MARK: - Bağlam

    static func olayOzeti(_ olaylar: [Olay]) -> String {
        var satirlar: [String] = []
        // Art arda aynı uygulama+proje odaklarını birleştir
        var birikim: (anahtar: String, ilk: Date, sure: Double, basliklar: [String])?
        func bosalt() {
            guard let b = birikim else { return }
            let dk = Int(b.sure / 60)
            if dk >= 1 {
                let bs = Array(Set(b.basliklar)).prefix(3).joined(separator: " | ")
                satirlar.append("\(Tarih.saat.string(from: b.ilk)) [odak \(dk) dk] \(b.anahtar)\(bs.isEmpty ? "" : " — \(bs)")")
            }
            birikim = nil
        }
        for o in olaylar {
            let saat = Tarih.saat.string(from: o.ts)
            switch o.tur {
            case "odak":
                let anahtar = "\(o.uygulama ?? "?")\(o.proje.map { " · \($0)" } ?? "")"
                if birikim?.anahtar == anahtar {
                    birikim!.sure += o.sure ?? 0
                    if let b = o.baslik { birikim!.basliklar.append(String(b.prefix(80))) }
                } else {
                    bosalt()
                    birikim = (anahtar, o.ts, o.sure ?? 0, o.baslik.map { [String($0.prefix(80))] } ?? [])
                }
            case "bosta":
                bosalt()
                let dk = Int((o.sure ?? 0) / 60)
                if dk >= 5 { satirlar.append("\(saat) [boşta \(dk) dk]") }
            case "istek":
                bosalt()
                satirlar.append("\(saat) [Claude Code isteği · \(o.proje ?? "?")] \(String((o.detay ?? "").prefix(400)))")
            case "yanit":
                bosalt()
                satirlar.append("\(saat) [Claude Code yanıtı · \(o.proje ?? "?")] \(String((o.detay ?? "").prefix(300)))")
            case "mail":
                bosalt()
                satirlar.append("\(saat) [yeni mail] \(o.baslik ?? "") — \(String((o.detay ?? "").prefix(350)))")
            case "commit":
                bosalt()
                satirlar.append("\(saat) [commit · \(o.proje ?? "?")] \(o.baslik ?? "")")
            case "dosya":
                bosalt()
                satirlar.append("\(saat) [dosya · \(o.proje ?? "?")] \(o.baslik ?? ""): \(String((o.detay ?? "").prefix(250)))")
            case "oturum-basladi", "oturum-bitti":
                bosalt()
                satirlar.append("\(saat) [Claude Code \(o.tur == "oturum-basladi" ? "oturumu açıldı" : "oturumu kapandı") · \(o.proje ?? "?")]")
            default:
                bosalt()
                satirlar.append("\(saat) [\(o.tur)] \(o.baslik ?? "")")
            }
        }
        bosalt()
        // Çok uzunsa en yenileri tut
        let metin = satirlar.joined(separator: "\n")
        return metin.count > 14000 ? "…\n" + String(metin.suffix(14000)) : metin
    }

    static func gorevMetni(_ gorevler: [Gorev]) -> String {
        let acik = gorevler.filter { !$0.tamamBugun }
        guard !acik.isEmpty else { return "(yok)" }
        return acik.map { g in
            "- \(g.baslik)\(g.tarih.map { " [\($0)]" } ?? "")\(g.saat.map { " ⏰\($0)" } ?? "")\(g.tekrar == "gunluk" ? " (her gün)" : "")"
        }.joined(separator: "\n")
    }

    // MARK: - Düşünme

    static let dusunmeSemasi = """
    {"type":"object","properties":{
      "gunluk_notu":{"type":"string","description":"Bu dönemde ne yapıldığının 2-5 maddelik Markdown özeti. Olay yoksa boş."},
      "durum_notu":{"type":"string","description":"Widget'ta görünecek tek kısa cümle, EN FAZLA 70 karakter, kullanıcıya hitaben."},
      "ogrenilenler":{"type":"array","items":{"type":"string"},"description":"Çalışma tarzı hakkında YENİ ve kalıcı çıkarımlar. Zaten bilinenleri tekrarlama. Çoğu zaman boş."},
      "sorular":{"type":"array","items":{"type":"object","properties":{
          "soru":{"type":"string"},"neden":{"type":"string"},"proje":{"type":"string"}},"required":["soru","neden"]}},
      "oneriler":{"type":"array","items":{"type":"object","properties":{
          "baslik":{"type":"string"},"aciklama":{"type":"string"},"proje":{"type":"string"},
          "claude_istegi":{"type":"string","description":"Onaylanırsa projede Claude Code'a verilecek istek; aksiyon değilse boş."}},
          "required":["baslik","aciklama"]}},
      "gorev_onerileri":{"type":"array","items":{"type":"object","properties":{
          "baslik":{"type":"string"},"tarih":{"type":"string","description":"yyyy-MM-dd"},"saat":{"type":"string","description":"HH:mm"}},
          "required":["baslik"]}}
    },"required":["gunluk_notu","durum_notu","ogrenilenler","sorular","oneriler","gorev_onerileri"]}
    """

    struct Dusunce {
        var gunlukNotu = ""
        var durumNotu = ""
        var ogrenilenler: [String] = []
        var kartlar: [Kart] = []
    }

    static func dusunmeIstemi(olaylar: [Olay], kartlar: [Kart], gorevler: [Gorev], mailOzeti: String?,
                              soruHakki: Int, simdi: String) -> String {
        let bekleyen = kartlar.filter { $0.durum == .bekliyor }.map { "- [\($0.tur.rawValue)] \($0.baslik)" }
        let gecmis = kartlar.filter { $0.durum != .bekliyor }.suffix(25)
            .map { "- [\($0.tur.rawValue) · \($0.durum.rawValue)] \($0.baslik)\($0.cevap.map { " → \($0)" } ?? "")\($0.redNedeni.map { " (red nedeni: \($0))" } ?? "")" }
        let devlog = Memory.son(Paths.sonDevlog, 3000)
        return """
        Şu an: \(Tarih.uzun.string(from: .now)). Kullanıcı şu an: \(simdi)

        ## Kullanıcının kendini tanıtması (ben.md)
        \(Memory.oku(Paths.ben).isEmpty ? "(henüz yazmadı)" : Memory.son(Paths.ben, 4000))

        ## Şimdiye kadar öğrendiklerin
        \(Memory.son(Paths.ogrenilenler, 12000))

        ## Sorularına verdiği son cevaplar
        \(Memory.son(Paths.cevaplar, 3000))

        ## Bugünün günlüğü (önceki düşünmelerin)
        \(Memory.son(Memory.gunlukBugun, 3000))

        ## Son olaylar (son düşünmeden bu yana)
        \(olayOzeti(olaylar).isEmpty ? "(yeni olay yok)" : olayOzeti(olaylar))

        ## Apple Mail gelen kutusu
        \(mailOzeti ?? "(mail izlenmiyor ya da Mail kapalı)")

        ## Açık görevler
        \(gorevMetni(gorevler))

        ## Cevap bekleyen kartlar (bunları tekrar sorma)
        \(bekleyen.isEmpty ? "(yok)" : bekleyen.joined(separator: "\n"))

        ## Daha önceki kartlar ve sonuçları (reddedilenlere benzer şey önerme)
        \(gecmis.isEmpty ? "(yok)" : gecmis.joined(separator: "\n"))

        ## Devlog sisteminin son çıktısı (ek kaynak)
        \(devlog.isEmpty ? "(yok)" : devlog)

        ---
        Görevin: son olaylara bakıp hafızanı güncelle ve gerekiyorsa kullanıcıyla etkileşime geç.
        - gunluk_notu: bu dönemde ne yaptığını kısa ve somut yaz (proje, konu, süre).
        - ogrenilenler: sadece gerçekten yeni ve tekrar eden kalıplar (çalışma saatleri, proje geçişleri, araç tercihleri, takıldığı konular).
        - sorular: bugün en fazla \(soruHakki) soru daha sorabilirsin; çoğu zaman 0 ya da 1 yeterli. Çalışma tarzını anlamana,
          belirsiz bir şeyi netleştirmene ya da yardım fırsatı bulmana yarayan, kolay cevaplanan sorular sor. Sıradan şeyi sorma.
        - oneriler: yalnız somut ve faydalıysa (ör. tekrarlanan bir hatayı düzeltmek, yarım kalan işi hatırlatmak, devlogdaki bir güvenlik uyarısı).
        - gorev_onerileri: konuşmalardan/olaylardan/maillerden çıkan, kullanıcının yapması gereken küçük işler. Emin değilsen önerme.
          Mail için: yalnız gerçek bir kişiden gelen ve cevap ya da işlem bekleyen mailler ("X'e dön: konu", "faturayı öde").
          Bültenleri, reklamları, otomatik bildirimleri (TestFlight, noreply, sosyal medya) yok say. Cevaplanmış mail için önerme.
          Aynı mail için daha önce kart açıldıysa tekrar önerme.
        Onaylanan bir aksiyonun (Claude Code'da başlatılan işin) gerçekten yapıldığını, olaylarda kanıt (commit, dosya değişikliği, yanıt) görmeden varsayma.
        Yeni olay yoksa ya da anlamlı bir şey yoksa dizileri boş bırak.
        """
    }

    static func dusun(olaylar: [Olay], kartlar: [Kart], gorevler: [Gorev], mailOzeti: String?, soruHakki: Int,
                      simdi: String, model: String) async throws -> Dusunce {
        let sonuc = try await ClaudeRunner.calistir(
            istek: dusunmeIstemi(olaylar: olaylar, kartlar: kartlar, gorevler: gorevler, mailOzeti: mailOzeti,
                                 soruHakki: soruHakki, simdi: simdi),
            sistem: kisilik, model: model, sema: dusunmeSemasi, zamanAsimi: 240)
        guard let j = sonuc.yapisal else { throw ClaudeRunner.Hata.basarisiz("yapısal çıktı yok") }
        var d = Dusunce()
        d.gunlukNotu = j["gunluk_notu"] as? String ?? ""
        d.durumNotu = j["durum_notu"] as? String ?? ""
        d.ogrenilenler = j["ogrenilenler"] as? [String] ?? []
        for s in (j["sorular"] as? [[String: Any]] ?? []).prefix(max(soruHakki, 0)) {
            guard let soru = s["soru"] as? String, !soru.isEmpty else { continue }
            d.kartlar.append(Kart(tur: .soru, baslik: soru, aciklama: s["neden"] as? String ?? "",
                                  proje: (s["proje"] as? String).flatMap { $0.isEmpty ? nil : $0 }))
        }
        for o in j["oneriler"] as? [[String: Any]] ?? [] {
            guard let b = o["baslik"] as? String, !b.isEmpty else { continue }
            let istek = (o["claude_istegi"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            d.kartlar.append(Kart(tur: .oneri, baslik: b, aciklama: o["aciklama"] as? String ?? "",
                                  proje: (o["proje"] as? String).flatMap { $0.isEmpty ? nil : $0 }, claudeIstek: istek))
        }
        for g in j["gorev_onerileri"] as? [[String: Any]] ?? [] {
            guard let b = g["baslik"] as? String, !b.isEmpty else { continue }
            d.kartlar.append(Kart(tur: .gorev, baslik: b,
                                  gorevTarih: (g["tarih"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                                  gorevSaat: (g["saat"] as? String).flatMap { $0.isEmpty ? nil : $0 }))
        }
        return d
    }

    // MARK: - Hafıza toparlama

    static let toparlamaSemasi = """
    {"type":"object","properties":{
      "profil":{"type":"string","description":"Toparlanmış yeni 'Öğrendiklerim' içeriği (Markdown, ## bölümler ve - maddeler)"},
      "degisiklikler":{"type":"array","items":{"type":"string"},"description":"Neyi birleştirdin, neyi çıkardın, neyi ekledin — kısa maddeler"}
    },"required":["profil","degisiklikler"]}
    """

    static func toparlamaIstemi() -> String {
        let fm = FileManager.default
        let gunlukler = ((try? fm.contentsOfDirectory(at: Paths.gunluk, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "md" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .prefix(7)
            .map { "### \($0.deletingPathExtension().lastPathComponent)\n" + String(Memory.oku($0).suffix(1800)) }
            .joined(separator: "\n\n")
        return """
        Bugün: \(Tarih.uzun.string(from: .now)). Kullanıcı hakkındaki hafızanı toparlama zamanı.

        ## Şu anki "Öğrendiklerim" dosyası (bunu yeniden yazacaksın)
        \(Memory.oku(Paths.ogrenilenler))

        ## Kullanıcının kendi yazdığı tanıtım (ben.md — DEĞİŞTİRME, yalnız referans)
        \(Memory.oku(Paths.ben).isEmpty ? "(boş)" : Memory.oku(Paths.ben))

        ## Sorularına verdiği cevaplar ve kart kararları
        \(Memory.son(Paths.cevaplar, 10000))

        ## Son 7 günün günlükleri
        \(gunlukler.isEmpty ? "(yok)" : gunlukler)

        ---
        "Öğrendiklerim" dosyasını düzenli bir profil olarak YENİDEN yaz:
        - Bölümler: ## Kimlik ve hayat · ## Projeler ve öncelikler · ## Çalışma tarzı ve ritim · ## Asistandan beklentileri ·
          ## Hatırlatılacaklar / açık konular · ## Diğer (boş bölümü yazma).
        - Hâlâ geçerli hiçbir bilgiyi kaybetme. Tekrarları tek maddede birleştir; çelişkide daha yeni olanı tut.
        - Cevaplardan ve günlüklerden çıkan kalıcı kalıpları ekle (ör. sık reddettiği öneri türleri, çalıştığı saatler).
        - Yalnız kanıtla eskidiği belli olanı çıkar (ör. tamamlanmış bir hatırlatma). Emin değilsen tut.
        - "Onaylandı" ya da "Claude Code'da başlatıldı" bir işin YAPILDIĞI anlamına gelmez; günlük/olaylarda kanıt yoksa
          "başlatıldı, sonucu doğrulanmadı" diye yaz. Asla kanıtsız "yapıldı/pushlandı" deme.
        - Maddeler kısa ve somut; önemliyse sonuna kısa tarih koy "(Eki 2026)". Toplam en fazla ~8000 karakter.
        - ben.md'deki bilgiyi aynen kopyalama; gerekirse "ben.md'ye bakınız" deme, sadece eksik kalanı yaz.
        degisiklikler: kullanıcıya göstereceğin kısa bir değişiklik listesi.
        """
    }

    // MARK: - Sohbet

    /// Sohbet ve kart konuşmalarının araçları: dosya okuma + yalnız proje-durumu betiği (git'e yazamaz)
    static let sohbetAraclari = ["Read", "Grep", "Glob", "Bash"]
    static var sohbetIzinleri: [String] {
        ["Read", "Grep", "Glob", "Bash(\(Paths.projeDurumuBetigi.path):*)"]
    }
    static var gitNotu: String {
        "Bir projenin git durumunu (dal, son commitler, commit/push edilmemiş işler) görmek için yalnız şu komutu çalıştırabilirsin: \(Paths.projeDurumuBetigi.path) <ProjeAdı>. Başka kabuk komutu çalıştıramazsın."
    }

    static let sohbetKurallari = """
    Bu bir sohbet. Kısa ve doğal cevap ver. Gerektiğinde ~/.macasistan/hafiza ve ~/Desktop/Projeler altındaki dosyaları okuyabilirsin (yalnız okuma).
    "Nerede kalmıştım?" gibi sorularda proje durumu betiğini, DEVLOG.md'deki son kaydı ve ~/.macasistan/olaylar.sqlite yerine günlükleri kullan.
    Eski sohbetler ~/.macasistan/sohbetler/*.json dosyalarında (baslik, ozet, mesajlar); kullanıcı geçmiş bir konuşmayı sorarsa oradan bak.
    Apple Mail gelen kutusunun son 7 günlük özeti ~/.macasistan/mail.md dosyasında (gönderen, konu, okundu/cevaplandı). Mail gönderemezsin.
    Araştırma istekleri: kullanıcı bir konunun derinlemesine araştırılmasını istediğinde (kütüphane/yaklaşım karşılaştırması,
      rakip ya da pazar incelemesi, bir hatanın kökü, yeni bir teknoloji…) uzun araştırmayı kendin yapma; ~/Desktop/Projeler/AraştırmaAlanı
      klasöründe Claude Code'a ver: <aksiyon proje="AraştırmaAlanı">…</aksiyon>. O klasördeki CLAUDE.md düzeni anlatır; isteğe
      araştırmanın sorusunu, hangi proje için olduğunu (varsa) ve beklenen çıktıyı yaz. Bağlamda AraştırmaAlanı'nda açık bir
      Claude Code terminali varsa oturum="kısa-id" ile onu seç. Kullanıcı araştırmayı gece yapılsın derse <gece proje="AraştırmaAlanı">
      kullan. Kısa bir bilgi sorusunu kendin cevapla; önceki araştırmalar için AraştırmaAlanı/INDEX.md dosyasına bakabilirsin.
    Cevabının içine şu etiketleri koyabilirsin (kullanıcı görmez, uygulama işler):
    <hatirla>kullanıcı hakkında kalıcı olarak hatırlanacak bilgi</hatirla>
    <gorev tarih="yyyy-MM-dd" saat="HH:mm" tekrar="gunluk">yapılacak iş</gorev>  (tarih/saat/tekrar isteğe bağlı; yalnız kullanıcı istediğinde ya da açıkça kabul ettiğinde)
    <aksiyon proje="ProjeAdı" oturum="kısa-id">Claude Code'a verilecek, net istek</aksiyon>
      (Bir projede kod/dosya/git işi yapılması gerekiyorsa: kendin yapamazsın ama bu etiketle kullanıcıya
       onay butonu çıkar. "Claude Code'a şunu söyle" gibi talimat yazmak yerine HER ZAMAN bu etiketi kullan.
       ÖNCE bağlamdaki Terminal oturumlarına bak: konuştuğumuz projede açık bir Claude Code terminali varsa
       oturum="kısa-id" ile onu seç; istek o terminaldeki, konuyu zaten bilen Claude Code'a yazılır, ekranın
       sonundaki konuşmanın devamı olarak kısa yazabilirsin. Açık terminal yoksa oturum yazma; yeni terminal
       açılır, isteği Claude Code'un hiç bağlamı olmadığını bilerek eksiksiz yaz.)
    <komut proje="ProjeAdı" oturum="kısa-id">tek satır kabuk komutu</komut>
      (Yalnız düz bir kabuk komutu yeterliyse — ör. npm run build, git pull, bir testi çalıştırmak. Kullanıcı onaylarsa
       o projenin boştaki kabuk terminalinde çalışır, yoksa yeni kabuk açılır. Yıkıcı komut (rm -rf, push --force,
       reset --hard vb.) önerme; gerekiyorsa Claude Code'a aksiyon olarak bırak.)
    <oneri proje="ProjeAdı" istek="Claude Code'a verilecek istek">kısa başlık</oneri>  (hemen değil, sonra değerlendirilecek bir fikir için kart açar)
    <terminal_kapat oturum="kısa-id"></terminal_kapat>  (bağlamdaki Terminal oturumlarından birini kapatır; oturum="hepsi" hepsini.
      Kullanıcı kapatmanı istediğinde ya da o terminaldeki işin bittiğini söylediğinde kullan. Hâlâ çalışan oturumu uygulama kapatmaz.)    <gece proje="ProjeAdı" baslik="kısa başlık">Gece Ajanı'na verilecek görev</gece>
      (YALNIZ kullanıcı bir işi Gece Ajanı'na bırakmak istediğini söylediğinde: "bunu gece ajanına verelim", "gece yapsın",
       "gece ajanına bırak" gibi. Gece sayfasına öneri olarak düşer; kullanıcı oradan işleme alır ya da kaldırır, sen başlatmazsın.
       Gece işçisi bu sohbeti görmeyecek: görevi tek başına anlaşılır, eksiksiz yaz (ne, nerede, neden, başarı ölçütü).
       Proje adını bağlamdaki projelerden tam yaz. Birden fazla bağımsız iş varsa her biri için ayrı etiket.)
    """

    static let kartKurallari = """
    Bu konuşma, senin daha önce kullanıcıya sunduğun TEK bir kart (soru, öneri ya da yapılacak) hakkında.
    Kısa ve doğal konuş. Kullanıcının itirazlarını ciddiye al; haklıysa fikrini değiştir, değilse nedenini kısaca açıkla.
    Gerektiğinde ~/.macasistan/hafiza ve ~/Desktop/Projeler altındaki dosyaları okuyabilirsin (yalnız okuma).
    Onaylamak ya da reddetmek kullanıcının işi; sen yalnız öner. Cevabına şu etiketleri koyabilirsin (kullanıcı görmez, uygulama işler):
    <guncelle baslik="yeni başlık" istek="Claude Code'a verilecek yeni istek" proje="ProjeAdı" tarih="yyyy-MM-dd" saat="HH:mm">yeni açıklama</guncelle>
      (konuşma sonucunda kartı değiştirmek gerekiyorsa; yalnız değişen nitelikleri yaz, açıklama boş kalabilir)
    <hatirla>kullanıcı hakkında kalıcı olarak hatırlanacak bilgi</hatirla>
    <aksiyon proje="ProjeAdı" oturum="kısa-id">Claude Code'a verilecek net istek</aksiyon>  (konuşmada yapılacak bir iş netleşirse; kullanıcıya onay butonu çıkar.
      "Claude Code'a şunu yaptır" diye tarif etmek yerine bu etiketi kullan. O projede açık bir Claude Code terminali
      varsa oturum="kısa-id" ile onu seç, istek oraya yazılır; yoksa oturum yazma, yeni terminal açılır)
    <gece proje="ProjeAdı" baslik="kısa başlık">Gece Ajanı'na verilecek görev</gece>
      (YALNIZ kullanıcı bir işi Gece Ajanı'na bırakmak istediğini söylediğinde: "bunu gece ajanına verelim", "gece yapsın",
       "gece ajanına bırak" gibi. Gece sayfasına öneri olarak düşer; kullanıcı oradan işleme alır ya da kaldırır, sen başlatmazsın.
       Gece işçisi bu sohbeti görmeyecek: görevi tek başına anlaşılır, eksiksiz yaz (ne, nerede, neden, başarı ölçütü).
       Proje adını bağlamdaki projelerden tam yaz. Birden fazla bağımsız iş varsa her biri için ayrı etiket.)
    Soru kartlarında: kullanıcının cevabını anladıysan kısaca özetle; gerçekten gerekiyorsa tek bir takip sorusu sor, sorgulamaya çevirme.
    """

    static func kartBaglami(_ k: Kart) -> String {
        var satirlar = ["[Kart — tür: \(k.tur.rawValue)", "Başlık: \(k.baslik)"]
        if !k.aciklama.isEmpty { satirlar.append("Açıklama/neden: \(k.aciklama)") }
        if let p = k.proje { satirlar.append("Proje: \(p)") }
        if let i = k.claudeIstek { satirlar.append("Onaylanırsa Claude Code'a verilecek istek: \(i)") }
        if k.gorevTarih != nil || k.gorevSaat != nil {
            satirlar.append("Önerilen zaman: \([k.gorevTarih, k.gorevSaat].compactMap { $0 }.joined(separator: " "))")
        }
        satirlar.append("Oluşturulma: \(Tarih.uzun.string(from: k.olusturma))]")
        return satirlar.joined(separator: "\n")
    }

    static let sohbetOzetSemasi = """
    {"type":"object","properties":{
      "baslik":{"type":"string","description":"Sohbetin konusu, en fazla 6 kelime"},
      "ozet":{"type":"string","description":"2-4 cümlelik özet: ne konuşuldu, ne karar verildi, ne yapıldı"},
      "ogrenilenler":{"type":"array","items":{"type":"string"},
        "description":"Konuşmadan çıkan, kullanıcı hakkında kalıcı ve YENİ bilgiler. Sohbette zaten 'Hatırladım' diye kaydedilmiş olanları tekrarlama. Çoğu zaman boş."}
    },"required":["baslik","ozet","ogrenilenler"]}
    """

    static func sohbetOzetIstemi(_ mesajlar: [SohbetMesaji]) -> String {
        let metin = mesajlar.map { "\($0.rol == .sen ? "Kullanıcı" : "Asistan") (\(Tarih.saat.string(from: $0.ts))): \($0.metin)" }
            .joined(separator: "\n\n")
        return """
        Aşağıdaki, kullanıcıyla yaptığın ve şimdi kapanan bir sohbet. Arşiv için başlık ve özet çıkar;
        kullanıcı hakkında kalıcı bir şey öğrendiysen ve henüz kaydetmediysen ogrenilenler'e yaz.

        \(metin.count > 30000 ? "…\n" + String(metin.suffix(30000)) : metin)
        """
    }

    static func sohbetBaglami(simdi: String, gorevler: [Gorev], terminaller: String) -> String {
        """
        [Bağlam — \(Tarih.uzun.string(from: .now)); kullanıcı şu an: \(simdi); açık görevler:
        \(gorevMetni(gorevler))
        MacAsistan Terminal sekmesindeki Claude Code oturumları:
        \(terminaller)]
        """
    }
}

extension Gorev {
    /// Günlük tekrarlı görevler yalnız bugün tamamlandıysa tamam sayılır.
    var tamamBugun: Bool {
        tekrar == "gunluk" ? tamamTarih == Tarih.bugun : tamam
    }
}
