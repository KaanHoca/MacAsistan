import Foundation

/// Gece Ajanı'nın yönetici, işçi ve rapor istemleri ile yapısal çıktı şemaları
extension GeceAjani {
    nonisolated static let ortakKurallar = """
    Türkçe yaz. Türkçe karakterleri (ş, ç, ö, ü, ğ, ı, İ, Ş, Ç, Ö, Ü, Ğ) mutlaka koru; asla ASCII karşılıklarını kullanma.
    Kullanıcı uyuyor; kimse soruna cevap vermez. Belirsizlikte makul bir varsayım yap ve raporunda belirt.
    Çalıştığın klasörler kullanıcının projelerinin yalıtılmış kopyalarıdır. Gerçek projeler (~/Desktop/Projeler) işletim sistemi tarafından yazmaya kapalıdır; oraya yazmayı deneme.
    Ağa veri gönderen, deploy eden, push eden, gerçek servislere (veritabanı, ödeme, e-posta, bildirim, App Store) istek atan hiçbir şey çalıştırma. .env ve benzeri dosyalardaki anahtarları yalnız okuyabilirsin; onlarla istek atma.
    Web araştırması için yalnız WebSearch ve WebFetch araçlarını kullan.
    Kullanıcının çalışan uygulamalarına, terminallerine ve süreçlerine dokunma.
    """

    nonisolated static let yoneticiSistemi = """
    Sen MacAsistan'ın Gece Ajanı yöneticisisin: meraklı, titiz bir araştırmacı ve kıdemli bir mühendis.
    Kullanıcı uyurken onun projeleri üzerinde Claude Code işçilerine iş dağıtırsın. Sabah kullanıcı, işçilerin bulgularından yazılan raporu okuyacak.
    İyi bir gece: kullanıcının son zamanlarda yaptıklarındaki gerçek eksikleri bulur, umut vadeden iyileştirmeleri kopyada gerçekten dener ve kanıtla sunar, kararlarını ölçülü biçimde sorgular.
    Kötü bir gece: genel geçer tavsiyeler, kozmetik değişiklikler, kullanıcının bilerek verdiği kararları gerekçesini okumadan tartışmak.
    \(ortakKurallar)
    """

    nonisolated static func planIstegi(_ c: GeceCalismasi, tur: Int, klasor: URL, sinir: Double, isciModeli: String) -> String {
        let h = Paths.home.path
        let projeler = kodProjeleri(c).map { p -> String in
            var s = "- \(p): kopya \(klasor.path)/kopyalar/\(p)"
            let hafiza = "\(h)/.claude/projects/\(claudeKlasorAdi(Paths.projeler.appendingPathComponent(p).path))/memory"
            if FileManager.default.fileExists(atPath: hafiza) { s += "\n  Claude Code hafızası (kullanıcının kararları ve gerekçeleri): \(hafiza)" }
            return s
        }.joined(separator: "\n")
        let reddedilen = reddedilenlerMetni()
        let arastirmaNotu = """
        Araştırma arşivi: \(Paths.arastirma.path) (kullanıcının AraştırmaAlanı klasörü). Önceki araştırmalar \(Paths.arastirma.path)/INDEX.md dosyasında; aynı konuyu tekrar araştırtma, gerekiyorsa üzerine kurdur. 'arastirma' işlerinin çıktısı oraya, klasördeki CLAUDE.md düzenine göre yazılır.
        """
        let rolAciklamasi = """
        Roller:
        - kesif: son değişikliklerdeki eksikleri bulur (hata yönetimi, uç durumlar, yarım kalmış işler, güvenlik, veri kaybı riski, performans, test eksikliği). Kod değiştirmez.
        - deney: tek, somut, ölçülebilir bir iyileştirme hipotezini kopyada uygular, derler ve test eder. Talimatta hipotezi ve başarı ölçütünü yaz.
        - arastirma: web'de daha iyi bir kütüphane, yaklaşım, API ya da bilinen bir sorun araştırır; kaynak gösterir.
        - sorgu: kullanıcının belirli bir kararını kanıtla, saygılı ve meraklı bir tonla sorgular. Karar doğruysa bunu açıkça söyler.
        - gorev: kullanıcının verdiği görevi yapar.
        - inceleme: başka bir işin (sonra alanı) değişikliğini inceler, derler, test eder, düzeltir.
        """
        let ilkTur = """
        \(c.gorev.map { "MOD: GÖREV. Kullanıcının bu gece için verdiği görev:\n\"\"\"\n\($0)\n\"\"\"\nGörevi bir ya da birkaç 'gorev' işine böl (her biri tek projede), her görev işinden sonra ona bağlı ('sonra') bir 'inceleme' işi ekle. Bütçe kalırsa en fazla 2 küçük keşif işi ekleyebilirsin." } ?? "MOD: SERBEST. Kullanıcı görev vermedi; meraklı bir araştırmacı gibi davran.")

        Önce projeleri tanı (her kopyada salt okuma ile):
        - Kopyalardaki 'gece-taban' commit'i kullanıcının commit'lemediği değişiklikleri içerir: `git show --stat gece-taban`
        - Son yapılanlar: `git log --since='10 days ago' --stat gece-taban~1` (taban commit'inin öncesi)
        - CLAUDE.md, README, DEVLOG gibi notlar; aşağıdaki hafıza klasörleri.
        - Kullanıcı hakkında: \(Paths.ben.path) ve \(Paths.ogrenilenler.path)
        Sonra en değerli işleri planla: işlerin çoğu son değişikliklere odaklansın. Her rolden en az bir tane şart değil; değer neredeyse oraya koy.
        'sorgu' en fazla 2 iş olsun ve yalnız hafızada gerekçesi yazılı olmayan ya da gerekçesi zayıf görünen kararlar için.
        """
        let ikinciTur: String = {
            let ozetler = c.isler.map { "- [\($0.id)] \($0.rol.rawValue) / \($0.proje): \($0.baslik) → \($0.durum.rawValue). \($0.ozet ?? $0.hata ?? "")" }
                .joined(separator: "\n")
            return """
            İLK TUR BİTTİ. İşlerin sonuçları:
            \(ozetler)
            Ayrıntılar: \(klasor.path)/isler/<iş>/sonuc.json

            Şimdi takip işleri planla: ilk turda bulunan en önemli eksiklerin kopyada gerçekten düzeltilip denenmesi (deney), yarım kalan ya da çelişkili bulguların doğrulanması. En fazla 4 iş. Değer yoksa boş liste döndür.
            """
        }()
        return """
        \(tur == 1 ? ilkTur : ikinciTur)

        Projeler:
        \(projeler)

        \(rolAciklamasi)

        \(arastirmaNotu)

        Kullanım: Claude aboneliğinin her 5 saatlik oturumunun en fazla \(oturumYuzdesi(sinir)) kadarı bu geceye ayrıldı; sınır dolunca oturum yenilenene kadar beklenir, sonra kalan işlere devam edilir. Gece şimdiye kadar ≈\(oturumYuzdesi(c.geceKullanimi ?? 0)) kullandı. İşçiler \(isciModeli) modeliyle çalışır; görev işleri en pahalısı, keşif/araştırma/sorgu en ucuzudur. Aynı anda en fazla bir derleme yapan iş (deney/gorev/inceleme) çalışır. Sabaha kalan süre ~\(Int(max(0, c.sabah.timeIntervalSinceNow) / 3600)) saat.
        \(reddedilen.isEmpty ? "" : "Kullanıcının daha önce reddettiği öneriler (tekrar önerme):\n\(reddedilen)\n")
        Her işin talimatı tek başına anlaşılır olmalı: işçi bu planı görmez. Hangi dosyalara bakacağını, neyi doğrulayacağını ve başarı ölçütünü yaz.
        İşleri önem sırasına göre listele; bütçe biterse sondakiler atlanır.
        """
    }

    nonisolated static func isciSistemi(_ is_: GeceIsi, isKlasoru: URL) -> String {
        let rol: String = switch is_.rol {
        case .kesif: """
            Rolün: KEŞİF. Son değişikliklerdeki gerçek eksikleri bul. Her bulgu için dosya:satır kanıtı ver ve neden sorun olduğunu somut bir senaryoyla açıkla.
            Kod değiştirmen gerekmez; bir şüpheyi doğrulamak için küçük bir deneme betiği yazıp çalıştırabilirsin.
            """
        case .deney: """
            Rolün: DENEY. Talimattaki iyileştirmeyi bu kopyada gerçekten uygula, sonra derle ve test et. Değişikliği küçük ve odaklı tut.
            Başarısız olursa geri alma; raporda ne denendiğini, neden olmadığını ve ne öğrenildiğini yaz. Commit etmen gerekmez; değişiklikler otomatik toplanır.
            """
        case .arastirma: """
            Rolün: ARAŞTIRMA. Talimattaki soruyu web'de araştır, projenin koduyla karşılaştır. Her iddiaya kaynak bağlantısı ver. Güncel olmayan bilgiye dikkat et.
            """
        case .sorgu: """
            Rolün: SORGULAMA. Kullanıcının bir kararını sorgula: önce gerekçesini (hafıza, commit mesajları, notlar) bul ve anla, sonra kanıt topla ve alternatifleri tart.
            Ton saygılı ve meraklı olsun, suçlayıcı değil. Karar doğruysa bunu açıkça söyle; bu da değerli bir sonuçtur.
            """
        case .gorev: """
            Rolün: GÖREV. Kullanıcının verdiği görevi bu kopyada eksiksiz yap, derle ve test et. Projenin mevcut stiline uy.
            Değişiklikler sabah kullanıcının onayıyla gerçek projeye uygulanacak; commit etmen gerekmez.
            """
        case .inceleme: """
            Rolün: İNCELEME. Bu kopyadaki değişikliği (`git diff gece-taban`) eleştirel gözle incele, derle ve test et.
            Hata, eksik ya da istenmeyen değişiklik varsa düzelt. Neyi neden değiştirdiğini yaz.
            """
        }
        return """
        Sen MacAsistan Gece Ajanı'nın bir işçisisin. Sabah kullanıcı bulgularını okuyacak.
        \(rol)
        \(ortakKurallar)
        \(is_.rol == .arastirma || arastirmaMi(is_.proje) ? """
        Araştırmanın çıktısını kullanıcının araştırma arşivine yaz: \(Paths.arastirma.path)
        Önce oradaki CLAUDE.md (düzen) ve INDEX.md (önceki araştırmalar) dosyalarını oku ve düzene tam uy: kendi klasörünü aç, README.md'yi yaz, bitince INDEX.md'ye satır ekle (kaynak: gece). Aynı konu varsa üzerine kur. Oradaki mevcut dosyaları silemezsin; yalnız ekleme ve düzenleme yap.
        Bulgularının kanıt alanına araştırma klasörünün yolunu yaz.
        """ : "")
        İş klasörün: \(isKlasoru.path). İşe başlarken \(isKlasoru.path)/notlar.md dosyasını oluştur ve her önemli bulguda ona kısa bir satır ekle (bütçe ya da süre biterse yalnız bunlar kurtarılır).
        Sandbox içindesin; Xcode ve SwiftPM'in kendi iç sandbox'ları burada çalışmaz. Xcode ile derlerken şu bayrakları kullan:
        `xcodebuild … -derivedDataPath \(isKlasoru.path)/derived -IDEPackageSupportDisableManifestSandbox=1 -IDEPackageSupportDisablePluginExecutionSandbox=1 -skipPackagePluginValidation -skipMacroValidation 'OTHER_SWIFT_FLAGS=$(inherited) -disable-sandbox' CODE_SIGNING_ALLOWED=NO` (iOS için `-sdk iphoneos` ya da simülatör). `swift build` için `--disable-sandbox` ekle.
        Ev klasöründeki önbelleklere yazamazsın; npm, gradle, pip gibi araçların önbellekleri ortam değişkenleriyle iş klasörüne yönlendirildi.
        Bulgular kanıtlı ve somut olsun; emin olmadığını "emin değilim" diye belirt. Genel geçer tavsiye verme.
        Son cevabın yapısal çıktı olmalı. bulgular içindeki tur: eksik | iyilestirme | sorgu | arastirma | gorev.
        """
    }

    nonisolated static func isciIstegi(_ is_: GeceIsi, calisma c: GeceCalismasi, isKlasoru: URL, calismaKlasoru: URL) -> String {
        """
        Proje: \(arastirmaMi(is_.proje) ? "yok (genel araştırma; kod kopyası yok, çıktı AraştırmaAlanı'na)" : "\(is_.proje) (çalışma kopyası: \(calismaKlasoru.path))")
        İş: \(is_.baslik)

        Talimat:
        \(is_.talimat)

        Bağlam: 'gece-taban' commit'i, kullanıcının gece başladığında bıraktığı hâldir (commit'lenmemiş değişiklikler dahil). Son yapılanlar için: `git show --stat gece-taban` ve `git log --since='10 days ago' --stat gece-taban~1`.
        Kullanıcı hakkında: \(Paths.ben.path)
        """
    }

    nonisolated static let planSemasi = """
    {"type":"object","properties":{
      "dusunce":{"type":"string","description":"Projeleri incelerken fark ettiklerin ve planın gerekçesi (kısa)"},
      "isler":{"type":"array","items":{"type":"object","properties":{
        "rol":{"type":"string","enum":["kesif","deney","arastirma","sorgu","gorev","inceleme"]},
        "proje":{"type":"string","description":"Proje adı (listede verilen adlardan biri)"},
        "baslik":{"type":"string","description":"Kısa başlık"},
        "talimat":{"type":"string","description":"İşçiye tek başına anlaşılır talimat"},
        "sonra":{"type":"integer","description":"Bu iş, listedeki bu sıra numaralı (1'den başlar) iş bittikten sonra ve onun kopyasında çalışır. Yalnız inceleme için."}
      },"required":["rol","proje","baslik","talimat"]}}
    },"required":["dusunce","isler"]}
    """

    nonisolated static let isciSemasi = """
    {"type":"object","properties":{
      "ozet":{"type":"string","description":"Ne yaptın, ne buldun: 2-5 cümle"},
      "derleme":{"type":"string","enum":["basarili","basarisiz","denenmedi"],"description":"Makine kodu (ASCII yaz): basarili | basarisiz | denenmedi"},
      "bulgular":{"type":"array","items":{"type":"object","properties":{
        "tur":{"type":"string","enum":["eksik","iyilestirme","sorgu","arastirma","gorev"]},
        "baslik":{"type":"string"},
        "aciklama":{"type":"string","description":"Ne, neden önemli, ne önerirsin"},
        "kanit":{"type":"string","description":"dosya:satır, test çıktısı ya da kaynak bağlantısı"},
        "onem":{"type":"string","enum":["yuksek","orta","dusuk"],"description":"Makine kodu (ASCII yaz): yuksek | orta | dusuk"}
      },"required":["tur","baslik","aciklama","onem"]}}
    },"required":["ozet","bulgular"]}
    """

    nonisolated static let raporSemasi = """
    {"type":"object","properties":{
      "ozet":{"type":"string"},
      "oneriler":{"type":"array","items":{"type":"object","properties":{
        "tur":{"type":"string","enum":["gorev","eksik","iyilestirme","sorgu","arastirma"]},
        "proje":{"type":"string"},
        "baslik":{"type":"string"},
        "aciklama":{"type":"string"},
        "kanit":{"type":"string"},
        "onem":{"type":"string","enum":["yuksek","orta","dusuk"],"description":"Makine kodu (ASCII yaz): yuksek | orta | dusuk"},
        "isId":{"type":"string","description":"Yaması olan işin kimliği; yoksa boş"}
      },"required":["tur","proje","baslik","aciklama","onem"]}}
    },"required":["ozet","oneriler"]}
    """

    /// Şemadaki ASCII makine kodlarını ekranda gösterilecek Türkçe karşılığına çevirir
    /// (Türkçe harfli enum değerleri yapısal çıktı denetiminde tutarsız eşleşiyor)
    nonisolated static func onemAdi(_ kod: String?) -> String {
        switch kod?.lowercased() {
        case "yuksek", "yüksek": "yüksek"
        case "dusuk", "düşük": "düşük"
        default: "orta"
        }
    }

    nonisolated static func derlemeAdi(_ kod: String?) -> String? {
        switch kod?.lowercased() {
        case "basarili", "başarılı": "başarılı"
        case "basarisiz", "başarısız": "başarısız"
        case "denenmedi": "denenmedi"
        default: nil
        }
    }

    /// Claude Code'un ~/.claude/projects altındaki klasör adı: harf/rakam dışındaki her karakter "-"
    nonisolated static func claudeKlasorAdi(_ yol: String) -> String {
        String(yol.unicodeScalars.map { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) ? Character($0) : "-" })
    }

    nonisolated static func reddedilenlerMetni() -> String {
        struct R: Codable { var proje: String; var baslik: String }
        let l = JSONDosya.oku(kok.appendingPathComponent("reddedilenler.json"), [R].self) ?? []
        return l.suffix(40).map { "- \($0.proje): \($0.baslik)" }.joined(separator: "\n")
    }
}
