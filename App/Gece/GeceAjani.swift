import AppKit
import Foundation
import IOKit.ps
import UserNotifications

/// Gece Ajanı: sen uyurken seçtiğin projelerin yalıtılmış kopyalarında Claude Code işçileri çalıştırır.
///
/// Güvenlik (üç katman):
/// 1. Projeler `~/.macasistan/gece/<gece>/kopyalar` altına APFS klonu olarak kopyalanır (ek disk yeri neredeyse sıfır),
///    kopyada `git remote` silinir.
/// 2. Her işçi `sandbox-exec` içinde çalışır: ev klasörüne yazma kapalı (gece klasörü ve önbellekler hariç),
///    başka süreçlere sinyal ve Apple Event gönderemez, uzak eşleme anahtarlarını ve ~/.ssh'yi okuyamaz.
/// 3. Claude Code izin kuralları: push, deploy, curl, ssh, kill, tmux… yasak.
///
/// Gerçek projeye yalnız sabah sen "Uygula" dediğinde, MacAsistan'ın kendisi (`git apply`) yazar.
@MainActor
final class GeceAjani: ObservableObject {
    static let shared = GeceAjani()

    struct Ayar: Codable {
        /// Gecelik bütçe, API eşdeğeri USD (abonelik limitinden harcanan payın ölçüsü)
        var butce: Double = 15
        var isciModeli = "sonnet"
        var yoneticiModeli = "opus"
        var esZamanli = 2
        var sabahSaat = 7
        var sabahDakika = 30
        var sonProjeler: [String] = []
        /// Her 5 saatlik oturumun en fazla bu kadarı (0-1); "ölçülü" = yarısı
        var oturumSiniri = 0.5

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let v = Ayar()
            butce = try c.decodeIfPresent(Double.self, forKey: .butce) ?? v.butce
            isciModeli = try c.decodeIfPresent(String.self, forKey: .isciModeli) ?? v.isciModeli
            yoneticiModeli = try c.decodeIfPresent(String.self, forKey: .yoneticiModeli) ?? v.yoneticiModeli
            esZamanli = try c.decodeIfPresent(Int.self, forKey: .esZamanli) ?? v.esZamanli
            sabahSaat = try c.decodeIfPresent(Int.self, forKey: .sabahSaat) ?? v.sabahSaat
            sabahDakika = try c.decodeIfPresent(Int.self, forKey: .sabahDakika) ?? v.sabahDakika
            sonProjeler = try c.decodeIfPresent([String].self, forKey: .sonProjeler) ?? v.sonProjeler
            oturumSiniri = try c.decodeIfPresent(Double.self, forKey: .oturumSiniri) ?? v.oturumSiniri
        }
    }

    @Published private(set) var calisma: GeceCalismasi?
    /// Eski gecelerin kimlikleri, yeniden eskiye
    @Published private(set) var gecmis: [String] = []
    @Published var ayar = Ayar() { didSet { JSONDosya.yaz(Self.ayarDosyasi, ayar) } }
    /// Gösterilen gece (varsayılan: son gece)
    @Published var secili: GeceCalismasi?
    /// Sohbetten gelen gece görevi önerileri (gece/gorev-onerileri.json)
    @Published private(set) var gorevOnerileri: [GeceGorevOnerisi] = []
    private static var onerilerDosyasi: URL { kok.appendingPathComponent("gorev-onerileri.json") }
    /// Gösterilen gecenin günlüğü (her adım tek cümle; dosyası <gece>/gunluk.jsonl)
    @Published private(set) var olaylar: [GeceOlayi] = []

    nonisolated static var kok: URL { Paths.root.appendingPathComponent("gece") }
    private static var ayarDosyasi: URL { kok.appendingPathComponent("ayarlar.json") }
    private static var reddedilenlerDosyasi: URL { kok.appendingPathComponent("reddedilenler.json") }
    private var klasor: URL? { calisma.map { Self.kok.appendingPathComponent($0.id) } }

    private var uyanik: Process?
    private let surecler = SurecListesi()
    private var durdurIstendi = false
    private var limitDoldu = false
    private var yurutuluyor = false
    private var zamanlayici: Timer?
    private var oturumBekleniyor = false

    private struct Reddedilen: Codable { var proje: String; var baslik: String; var tarih: Date }

    private init() {}

    // MARK: - Açılış

    func hazirla() {
        try? FileManager.default.createDirectory(at: Self.kok, withIntermediateDirectories: true)
        ayar = JSONDosya.oku(Self.ayarDosyasi, Ayar.self) ?? Ayar()
        gorevOnerileri = JSONDosya.oku(Self.onerilerDosyasi, [GeceGorevOnerisi].self) ?? []
        gecmisiYukle()
        if let son = gecmis.first { calisma = Self.oku(son) }
        secili = calisma
        olaylar = calisma.map { Self.olaylariOku($0.id) } ?? []
        Task.detached(priority: .background) { Self.eskileriTemizle() }

        // Uygulama gece yarıda kapandıysa (güncelleme, çökme) kaldığı yerden sür
        if var c = calisma, c.aktif {
            if Date.now >= c.sabah {
                c.not = "MacAsistan kapandığı için yarıda kaldı"
                log("MacAsistan sabaha kadar kapalı kaldığı için gece yarıda kaldı; bitmiş işlerden rapor yazılacak.")
                for i in c.isler.indices where c.isler[i].durum == .calisiyor || c.isler[i].durum == .sirada {
                    c.isler[i].durum = .atlandi
                }
                c.durum = c.isler.contains { $0.durum == .bitti } ? .raporYaziliyor : .hata
                calisma = c
                kaydet()
                if c.durum == .raporYaziliyor { Task { await yurut() } }
            } else {
                Self.yetimleriDurdur(Self.kok.appendingPathComponent(c.id))
                for i in c.isler.indices where c.isler[i].durum == .calisiyor {
                    c.isler[i].durum = .sirada
                    c.isler[i].baslangic = nil
                }
                c.not = "MacAsistan yeniden açıldı; kaldığı yerden sürüyor"
                log("MacAsistan yeniden açıldı; önceki işçi süreçleri durduruldu, yarıda kalan işler yeniden sıraya alındı.")
                calisma = c
                kaydet()
                Task { await yurut() }
            }
        }

        zamanlayici = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { GeceAjani.shared.sabahKontrol() }
        }
        sabahKontrol()
    }

    private func gecmisiYukle() {
        let icerik = (try? FileManager.default.contentsOfDirectory(at: Self.kok, includingPropertiesForKeys: nil)) ?? []
        gecmis = icerik.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("calisma.json").path) }
            .map(\.lastPathComponent).sorted(by: >)
    }

    static func oku(_ id: String) -> GeceCalismasi? {
        JSONDosya.oku(kok.appendingPathComponent(id).appendingPathComponent("calisma.json"), GeceCalismasi.self)
    }

    func goster(_ id: String) {
        secili = id == calisma?.id ? calisma : Self.oku(id)
        olaylar = Self.olaylariOku(id)
    }

    // MARK: - Günlük

    nonisolated static func gunlukDosyasi(_ gece: String) -> URL {
        kok.appendingPathComponent(gece).appendingPathComponent("gunluk.jsonl")
    }

    nonisolated static func olaylariOku(_ gece: String) -> [GeceOlayi] {
        guard let metin = try? String(contentsOf: gunlukDosyasi(gece), encoding: .utf8) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return metin.split(separator: "\n").compactMap { try? dec.decode(GeceOlayi.self, from: Data($0.utf8)) }
    }

    /// Günlüğe bir cümle ekler (isId nil = yönetici). gece verilmezse çalışan gece.
    func log(_ metin: String, is isId: String? = nil, gece: String? = nil) {
        guard let id = gece ?? calisma?.id else { return }
        let o = GeceOlayi(zaman: .now, isId: isId, metin: metin)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if var veri = try? enc.encode(o) {
            veri.append(0x0A)
            let url = Self.gunlukDosyasi(id)
            if let h = try? FileHandle(forWritingTo: url) {
                _ = try? h.seekToEnd(); try? h.write(contentsOf: veri); try? h.close()
            } else {
                try? veri.write(to: url)
            }
        }
        if secili?.id == id {
            olaylar.append(o)
            if olaylar.count > 6000 { olaylar.removeFirst(1000) }
        }
    }

    /// İşçi akışından gelen cümle (arka plan kuyruğundan; sıra korunsun diye ana kuyruğa sırayla)
    nonisolated private func isciOlayi(_ isId: String) -> @Sendable (String) -> Void {
        { metin in DispatchQueue.main.async { MainActor.assumeIsolated { GeceAjani.shared.log(metin, is: isId) } } }
    }

    nonisolated private func kullanimOlayi() -> @Sendable (Kullanim) -> Void {
        { k in DispatchQueue.main.async { MainActor.assumeIsolated { GeceAjani.shared.kullanimGeldi(k) } } }
    }

    /// Abonelik kullanımı geldi: gecenin oturum payını biriktir, değişince günlüğe yaz;
    /// haftalık sınıra ulaşınca gündüze pay kalsın diye yeni iş başlatma
    private func kullanimGeldi(_ k: Kullanim) {
        guard let c = calisma, c.aktif else { return }
        func saat(_ d: Date?) -> String { d.map { Tarih.saat.string(from: $0) } ?? "?" }
        if let bes = k.bes {
            if let r = k.sifirlanma, let eski = c.pencereSifirlanma, abs(r.timeIntervalSince(eski)) < 120 {
                // Aynı oturum: artış gecenin
                let artis = max(0, bes - (c.kullanim5s ?? bes))
                guncelle { $0.geceKullanimi = ($0.geceKullanimi ?? 0) + artis; $0.kullanim5s = bes }
            } else if c.pencereSifirlanma == nil {
                guncelle { $0.geceKullanimi = $0.geceKullanimi ?? 0; $0.pencereBaslangici = bes; $0.kullanim5s = bes
                           $0.pencereSifirlanma = k.sifirlanma }
                log("Ölçüm: 5 saatlik oturum şu an \(oturumYuzdesi(bes)) dolu, \(saat(k.sifirlanma))'de yenilenecek; haftalık \(k.hafta.map(oturumYuzdesi) ?? "?").")
            } else {
                // Oturum yenilendi: yeni oturumdaki kullanımın tamamı gecenin sayılır
                guncelle { $0.geceKullanimi = ($0.geceKullanimi ?? 0) + bes; $0.pencereBaslangici = 0; $0.kullanim5s = bes
                           $0.pencereSifirlanma = k.sifirlanma }
                log("5 saatlik oturum yenilendi (şu an \(oturumYuzdesi(bes)) dolu, \(saat(k.sifirlanma))'de yeniden yenilenecek).")
            }
        }
        if let h = k.hafta {
            let eski = c.kullanimHafta
            guncelle { $0.kullanimHafta = h }
            if let eski, h - eski >= 0.02 { log("Haftalık kullanım \(oturumYuzdesi(h)) oldu.") }
        }
        if let c2 = calisma, let eskiOturum = c.kullanim5s, let bes = k.bes, bes - eskiOturum >= 0.05 {
            log("Bu gece şu ana kadar oturumun \(oturumYuzdesi(c2.geceKullanimi ?? 0)) kadarını kullandı (bu oturumda \(oturumYuzdesi(c2.buOturumda))).")
        }
        if k.reddedildi, !limitDoldu {
            limitDoldu = true
            log("Kullanım limiti doldu; yeni iş başlatılmıyor.")
        } else if let h = k.hafta, h >= Self.haftalikSinir, !limitDoldu {
            limitDoldu = true
            guncelle { $0.not = "Haftalık kullanım \(oturumYuzdesi(h)); gündüze pay kalsın diye yeni iş başlatılmıyor" }
            log("Haftalık kullanım \(oturumYuzdesi(h)) oldu; gündüze pay kalsın diye yeni iş başlatılmıyor.")
        }
    }

    /// Çok ucuz bir çağrıyla (haiku, araçsız) güncel oturum kullanımını ölç
    private func olc() async {
        if let k = await Self.kullanimOlc() { kullanimGeldi(k) }
    }

    /// Haftalık abonelik kullanımı bu orana ulaşınca yeni iş başlatılmaz
    static let haftalikSinir = 0.9

    private func kaydet() {
        guard let c = calisma else { return }
        JSONDosya.yaz(Self.kok.appendingPathComponent(c.id).appendingPathComponent("calisma.json"), c)
        if secili == nil || secili?.id == c.id { secili = c }
    }

    private func guncelle(_ degis: (inout GeceCalismasi) -> Void) {
        guard var c = calisma else { return }
        degis(&c)
        calisma = c
        kaydet()
    }

    private func isGuncelle(_ id: String, _ degis: (inout GeceIsi) -> Void) {
        guncelle { c in
            if let i = c.isler.firstIndex(where: { $0.id == id }) { degis(&c.isler[i]) }
        }
    }

    // MARK: - Sohbetten gelen öneriler

    private func onerileriKaydet() { JSONDosya.yaz(Self.onerilerDosyasi, gorevOnerileri) }

    /// Sohbette "bunu gece ajanına verelim" denince asistanın <gece> etiketiyle bıraktığı öneri
    func oneriEkle(proje: String?, baslik: String, metin: String) {
        let gecerli = proje.flatMap { p in YeniTerminalMenusu.projeAdlari().first { $0.localizedCaseInsensitiveCompare(p) == .orderedSame } }
        gorevOnerileri.append(GeceGorevOnerisi(proje: gecerli, baslik: baslik, metin: metin))
        onerileriKaydet()
    }

    func oneriKaldir(_ id: UUID) {
        gorevOnerileri.removeAll { $0.id == id }
        onerileriKaydet()
    }

    func oneriVazgec(_ id: UUID) {
        guard let i = gorevOnerileri.firstIndex(where: { $0.id == id }) else { return }
        gorevOnerileri[i].secili = false
        onerileriKaydet()
    }

    enum OneriSonucu {
        case geceyeEklendi
        case isaretlendi(String)
        case hata(String)

        var metin: String {
            switch self {
            case .geceyeEklendi: "Çalışan geceye eklendi."
            case .isaretlendi(let m), .hata(let m): m
            }
        }
    }

    /// "İşleme al": çalışan gece varsa hemen ona görev (ve inceleme) olarak eklenir; yoksa bir sonraki gece için işaretlenir.
    func oneriIsle(_ id: UUID) async -> OneriSonucu {
        guard let i = gorevOnerileri.firstIndex(where: { $0.id == id }) else { return .hata("Öneri bulunamadı.") }
        let o = gorevOnerileri[i]
        guard let c = calisma, c.aktif, let klasor else {
            gorevOnerileri[i].secili = true
            onerileriKaydet()
            return .isaretlendi("Gece başlatıldığında işlenecek.")
        }
        let erteleme: String? = if durdurIstendi || ![.planlaniyor, .calisiyor].contains(c.durum) {
            "Gece bitmek üzere"
        } else if c.sabah.timeIntervalSinceNow < 90 * 60 {
            "Sabaha az kaldı"
        } else { nil }
        if let erteleme {
            gorevOnerileri[i].secili = true
            onerileriKaydet()
            return .isaretlendi("\(erteleme); öneri bir sonraki gece için işaretlendi.")
        }
        guard let p = o.proje ?? (c.projeler.count == 1 ? c.projeler[0] : nil) else {
            return .hata("Önerinin projesi belli değil; sohbette hangi proje olduğunu söyleyip yeniden ekletebilirsin.")
        }
        guard !p.contains("/"), FileManager.default.fileExists(atPath: Paths.projeler.appendingPathComponent(p).path) else {
            return .hata("\(p) projesi bulunamadı.")
        }
        let n = Set((calisma?.isler ?? []).filter { $0.id.hasPrefix("s") }.map { $0.id.split(separator: "-")[0] }).count + 1
        let gorevId = "s\(n)-1"
        if Self.arastirmaMi(p) {
            guncelle { c in
                if !c.projeler.contains(p) { c.projeler.append(p) }
                c.isler.append(GeceIsi(id: gorevId, rol: .arastirma, proje: p, baslik: o.baslik, talimat: o.metin))
            }
            gorevOnerileri.remove(at: i)
            onerileriKaydet()
            log("Sohbetten gelen araştırma çalışan geceye eklendi: \(o.baslik); sonucu AraştırmaAlanı'na yazılacak.", is: gorevId)
            return .geceyeEklendi
        }
        if !c.projeler.contains(p) {
            guard await projeKopyala(p, klasor) else { return .hata("\(p) kopyalanamadı.") }
            guncelle { $0.projeler.append(p) }
        }
        guncelle { c in
            c.isler.append(GeceIsi(id: gorevId, rol: .gorev, proje: p, baslik: o.baslik, talimat: o.metin))
            c.isler.append(GeceIsi(id: "s\(n)-2", rol: .inceleme, proje: p, baslik: "Gözden geçirme: \(o.baslik)",
                                   talimat: Self.incelemeTalimati, sonra: gorevId))
        }
        gorevOnerileri.remove(at: i)
        onerileriKaydet()
        log("Sohbetten gelen öneri çalışan geceye eklendi: \(o.baslik) (\(p)); ardından gözden geçirilecek.", is: gorevId)
        return .geceyeEklendi
    }

    /// AraştırmaAlanı kopyalanmaz: araştırma işleri doğrudan gerçek klasöre yazar (yalnız oraya, silmeden)
    nonisolated static func arastirmaMi(_ p: String) -> Bool { p == Paths.arastirmaAdi }
    nonisolated static func kodProjeleri(_ c: GeceCalismasi) -> [String] { c.projeler.filter { !arastirmaMi($0) } }

    nonisolated static let incelemeTalimati = "Görev işçisinin yaptığı değişikliği eleştirel gözle incele (git diff gece-taban). Derle ve test et; hata, eksik ya da istenmeyen değişiklik varsa düzelt. Neyi neden değiştirdiğini yaz."

    // MARK: - Başlat / durdur

    /// Varsayılan sabah: bir sonraki ayarlı saat
    func varsayilanSabah() -> Date {
        let tk = Calendar.current
        var b = tk.dateComponents([.year, .month, .day], from: .now)
        b.hour = ayar.sabahSaat; b.minute = ayar.sabahDakika
        let bugun = tk.date(from: b) ?? .now
        return bugun > .now.addingTimeInterval(3600) ? bugun : tk.date(byAdding: .day, value: 1, to: bugun) ?? bugun
    }

    var sarjda: Bool {
        guard let bilgi = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let tur = IOPSGetProvidingPowerSourceType(bilgi)?.takeUnretainedValue() as String? else { return true }
        return tur == kIOPMACPowerKey
    }

    nonisolated static var bosDiskGB: Double {
        let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Double(v?.volumeAvailableCapacityForImportantUsage ?? 0) / 1_073_741_824
    }

    /// Hata metni döner; nil = başladı
    @discardableResult
    func baslat(projeler secilenProjeler: [String], gorev: String?, sabah: Date) -> String? {
        if calisma?.aktif == true { return "Zaten çalışan bir gece var." }
        // "İşleme al" ile işaretlenen sohbet önerileri bu gecenin görevine katılır, projeleri kendiliğinden seçilir
        let tumIsaretli = gorevOnerileri.filter(\.secili)
        // Araştırma önerileri görev metnine katılmaz; her biri ayrı araştırma işi olur
        let arastirmalar = tumIsaretli.filter { $0.proje.map(Self.arastirmaMi) == true }
        let isaretli = tumIsaretli.filter { $0.proje.map(Self.arastirmaMi) != true }
        var projeler = secilenProjeler
        for p in tumIsaretli.compactMap(\.proje) where !projeler.contains(p) { projeler.append(p) }
        var gorev = gorev?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !isaretli.isEmpty {
            let liste = isaretli.enumerated().map { n, o in
                "\(n + 1). [\(o.proje ?? "proje belirtilmedi")] \(o.baslik)\n\(o.metin)"
            }.joined(separator: "\n\n")
            if gorev.isEmpty && isaretli.count == 1 {
                gorev = isaretli[0].metin
            } else {
                gorev += (gorev.isEmpty ? "" : "\n\n") + "Sohbette kararlaştırılan görevler:\n\(liste)"
            }
        }
        if projeler.isEmpty { return "En az bir proje seç." }
        if ClaudeRunner.yol == nil { return "claude komutu bulunamadı." }
        if sabah < .now.addingTimeInterval(30 * 60) { return "Sabah saati en az 30 dakika sonra olmalı." }
        if Self.bosDiskGB < 10 { return "Diskte 10 GB'tan az boş yer var." }

        let bicim = DateFormatter()
        bicim.dateFormat = "yyyy-MM-dd_HHmm"
        let id = bicim.string(from: .now)
        let k = Self.kok.appendingPathComponent(id)
        try? FileManager.default.createDirectory(at: k.appendingPathComponent("isler"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: k.appendingPathComponent("kopyalar"), withIntermediateDirectories: true)

        calisma = GeceCalismasi(id: id, baslangic: .now, sabah: sabah, gorev: gorev.isEmpty ? nil : gorev,
                                projeler: projeler, butce: ayar.butce)
        calisma?.oturumSiniri = ayar.oturumSiniri
        calisma?.isler = arastirmalar.enumerated().map { n, o in
            GeceIsi(id: "a\(n + 1)", rol: .arastirma, proje: Paths.arastirmaAdi, baslik: o.baslik, talimat: o.metin)
        }
        secili = calisma
        olaylar = []
        ayar.sonProjeler = projeler
        kaydet()
        gecmisiYukle()
        log("Gece başladı: \(projeler.joined(separator: ", ")); sabah \(Tarih.saat.string(from: sabah)), 5 saatlik oturum başına sınır \(oturumYuzdesi(ayar.oturumSiniri)), işçi modeli \(ayar.isciModeli).")
        if let g = calisma?.gorev { log("Görev: \(g)") } else { log("Görev verilmedi; serbest araştırma yapılacak.") }
        for o in tumIsaretli { log("Sohbetten gelen öneri işleme alındı: \(o.baslik)\(o.proje.map { " (\($0))" } ?? "").") }
        gorevOnerileri.removeAll(where: \.secili)
        onerileriKaydet()
        Task { await yurut() }
        return nil
    }

    /// Çalışan işçileri durdurur; bitenlerden hemen rapor yazılır
    func durdur() {
        guard calisma?.aktif == true else { return }
        durdurIstendi = true
        log("Gece durduruldu; çalışan işçiler sonlandırılıyor.")
        surecler.hepsiniDurdur()
        guncelle { $0.not = "Durduruldu; bitenlerden rapor yazılıyor" }
    }

    // MARK: - Ana döngü

    private func yurut() async {
        guard !yurutuluyor, let klasor else { return }
        yurutuluyor = true
        defer { yurutuluyor = false }
        durdurIstendi = false
        limitDoldu = false
        uyanikTut(true)
        await olc()

        if calisma?.durum == .hazirlaniyor {
            await hazirlik(klasor)
            guncelle { $0.durum = .planlaniyor }
        }
        if calisma?.durum == .planlaniyor, !durdurIstendi {
            await planla(tur: 1)
            guncelle { $0.durum = .calisiyor }
        }
        if calisma?.durum == .calisiyor || calisma?.durum == .planlaniyor {
            await isleriYurut()
            for is_ in calisma?.isler ?? [] where is_.durum == .sirada { log("Atlandı: \(is_.baslik).", is: is_.id) }
            guncelle { c in
                for i in c.isler.indices where c.isler[i].durum == .sirada { c.isler[i].durum = .atlandi }
                c.durum = .raporYaziliyor
            }
        }
        if calisma?.durum == .raporYaziliyor {
            await raporYaz()
            await olc()
            let erken = durdurIstendi
            guncelle { c in
                c.durum = .bitti
                c.bitti = .now
                c.not = erken ? "Erken durduruldu" : (limitDoldu ? "Kullanım limiti dolduğu için erken bitti" : nil)
                if erken { c.bildirildi = true }
            }
            if let c = calisma {
                log("Gece bitti: \(c.isler.filter { $0.durum == .bitti }.count)/\(c.isler.count) iş tamamlandı; toplam 5 saatlik oturumun ≈\(oturumYuzdesi(c.geceKullanimi ?? 0)) kadarı kullanıldı.")
            }
            sabahKontrol()
        }
        uyanikTut(false)
        Self.derlemeCiktilariniSil(klasor)
        log("Derleme çıktıları silindi; kopyalar ve yamalar duruyor.")
    }

    private func hazirlik(_ klasor: URL) async {
        guard let c = calisma else { return }
        var hazirlar: [String] = []
        for p in c.projeler {
            if Self.arastirmaMi(p) { hazirlar.append(p); continue }   // araştırma klasörü kopyalanmaz
            if await projeKopyala(p, klasor) { hazirlar.append(p) }
        }
        guncelle { $0.projeler = hazirlar; $0.not = nil }
    }

    /// Projeyi gecenin kopyalar klasörüne APFS klonu olarak kopyalar ve gece-taban'ı hazırlar
    private func projeKopyala(_ p: String, _ klasor: URL) async -> Bool {
        guncelle { $0.not = "\(p) kopyalanıyor" }
        log("\(p) kopyalanıyor (APFS klonu).")
        let kaynak = Paths.projeler.appendingPathComponent(p)
        let hedef = klasor.appendingPathComponent("kopyalar").appendingPathComponent(p)
        let hata = await Self.arkaPlanda { () -> String? in
            do {
                if !FileManager.default.fileExists(atPath: hedef.path) { try Self.kopyala(kaynak, hedef) }
                return Self.tabanHazirla(hedef)
            } catch { return error.localizedDescription }
        }
        if let hata {
            guncelle { $0.not = "\(p) kopyalanamadı: \(hata)" }
            log("\(p) kopyalanamadı: \(hata)")
            return false
        }
        guncelle { $0.not = nil }
        log("\(p) kopyalandı; uzak depo bağlantısı silindi, o anki hâli gece-taban olarak işaretlendi.")
        return true
    }

    private func isleriYurut() async {
        while !durdurIstendi {
            guard let c = calisma else { return }
            let calisanlar = c.isler.filter { $0.durum == .calisiyor }
            let zamanVar = Date.now < c.sabah.addingTimeInterval(-20 * 60)
            // Kullanım oranları yüzde birimlerinde geliyor; kayan nokta artığı (0,00999…) sınırı kaçırmasın
            let oturumDolu = c.buOturumda >= (c.oturumSiniri ?? ayar.oturumSiniri) - 0.0005 || (c.kullanim5s ?? 0) >= 0.97
            let diskVar = Self.bosDiskGB >= 8

            // Bağımlı olduğu iş başarısızsa atla
            for is_ in c.isler where is_.durum == .sirada {
                if let s = is_.sonra, let o = c.isler.first(where: { $0.id == s }), [.basarisiz, .atlandi].contains(o.durum) {
                    isGuncelle(is_.id) { $0.durum = .atlandi; $0.hata = "Bağlı olduğu iş tamamlanamadı" }
                    log("Atlandı: \(is_.baslik) (bağlı olduğu iş tamamlanamadı).", is: is_.id)
                }
            }

            if zamanVar, !oturumDolu, !limitDoldu, calisanlar.count < max(1, ayar.esZamanli),
               let sec = secilebilir(c, calisanlar: calisanlar, diskVar: diskVar) {
                let id = sec.id
                isGuncelle(id) { $0.durum = .calisiyor; $0.baslangic = .now; $0.hata = nil }
                Task { await self.isCalistir(id) }
                continue
            }

            if calisanlar.isEmpty {
                let siradaVar = calisma?.isler.contains { $0.durum == .sirada } ?? false
                if !zamanVar || limitDoldu {
                    if siradaVar, !zamanVar { log("Sabaha 20 dakikadan az kaldı; yeni iş başlatılmıyor.") }
                    break
                }
                // Serbest modda zaman kaldıysa: ilk turun bulgularına göre takip işleri
                let ikinciTurOlur = c.gorev == nil && !Self.kodProjeleri(c).isEmpty && !c.isler.contains { $0.id.hasPrefix("t2-") }
                    && c.sabah.timeIntervalSinceNow / 3600 > 1.5
                if !siradaVar && !ikinciTurOlur { break }
                if oturumDolu {
                    if await oturumuBekle() { continue }
                    break
                }
                if !siradaVar {
                    log("İlk tur bitti; oturumda pay ve zaman kaldığı için takip işleri planlanıyor.")
                    await planla(tur: 2)
                    if calisma?.isler.contains(where: { $0.durum == .sirada }) == true { continue }
                    break
                }
                if !diskVar {
                    guncelle { $0.not = "Diskte yer azaldı; ağır işler atlanıyor" }
                    log("Diskte 8 GB'tan az yer kaldı; derleme yapan işler atlanıyor.")
                    break
                }
            }
            try? await Task.sleep(for: .seconds(3))
        }
        // Durdurulduysa çalışanların bitmesini bekle (süreçler sonlandırıldı, sonuçları kaydedilsin)
        while calisma?.isler.contains(where: { $0.durum == .calisiyor }) == true {
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func secilebilir(_ c: GeceCalismasi, calisanlar: [GeceIsi], diskVar: Bool) -> GeceIsi? {
        let agirCalisiyor = calisanlar.contains { $0.rol.agir }
        return c.isler.first { is_ in
            guard is_.durum == .sirada else { return false }
            if let s = is_.sonra, c.isler.first(where: { $0.id == s })?.durum != .bitti { return false }
            if is_.rol.agir && (agirCalisiyor || !diskVar) { return false }
            return true
        }
    }

    /// Bu oturumda sınır doldu: oturum sabahtan önce yenilenecekse bekle (true = döngü sürsün), yenilenmeyecekse false
    private func oturumuBekle() async -> Bool {
        guard let c = calisma else { return false }
        let sinir = c.oturumSiniri ?? ayar.oturumSiniri
        guard let yenilenme = c.pencereSifirlanma, yenilenme < c.sabah.addingTimeInterval(-30 * 60) else {
            log("Bu oturumun \(oturumYuzdesi(c.buOturumda)) kadarı kullanıldı (sınır \(oturumYuzdesi(sinir))) ve oturum sabahtan önce yenilenmiyor; yeni iş başlatılmıyor.")
            return false
        }
        if !oturumBekleniyor {
            oturumBekleniyor = true
            guncelle { $0.not = "Oturum sınırı doldu; \(Tarih.saat.string(from: yenilenme))'de devam edilecek" }
            log("Bu oturumun \(oturumYuzdesi(c.buOturumda)) kadarı kullanıldı (sınır \(oturumYuzdesi(sinir))); oturum \(Tarih.saat.string(from: yenilenme))'de yenilenince devam edilecek.")
        }
        if Date.now > yenilenme.addingTimeInterval(60) {
            await olc()
            if let c2 = calisma, c2.buOturumda < sinir - 0.0005, (c2.kullanim5s ?? 0) < 0.97 {
                oturumBekleniyor = false
                guncelle { $0.not = nil }
                log("Oturum yenilendi; işlere devam ediliyor.")
                return true
            }
            await bekle(300)   // ölçüm henüz yeni oturumu göstermiyor
        } else {
            await bekle(30)
        }
        return true
    }

    /// Durdur düğmesine çabuk tepki vermek için kısa parçalarla bekler
    private func bekle(_ saniye: Int) async {
        for _ in 0..<max(1, saniye / 5) where !durdurIstendi { try? await Task.sleep(for: .seconds(5)) }
    }

    private static func tavan(_ r: GeceIsi.Rol) -> Double {
        switch r {
        case .gorev: 0.45
        case .deney: 0.15
        case .inceleme: 0.12
        case .kesif: 0.10
        case .arastirma, .sorgu: 0.08
        }
    }

    private static func sure(_ r: GeceIsi.Rol) -> TimeInterval {
        switch r {
        case .gorev: 4 * 3600
        case .deney: 90 * 60
        case .inceleme: 60 * 60
        case .kesif, .arastirma, .sorgu: 45 * 60
        }
    }

    // MARK: - İşçi

    private func isCalistir(_ id: String) async {
        guard let klasor, let c = calisma, let is_ = c.isler.first(where: { $0.id == id }) else { return }
        let isKlasoru = klasor.appendingPathComponent("isler").appendingPathComponent(id)
        let calismaKlasoru: URL
        if let s = is_.sonra {
            // İnceleme, incelediği işin kopyasında çalışır (düzeltmeleri aynı yamaya eklenir)
            calismaKlasoru = klasor.appendingPathComponent("isler").appendingPathComponent(s).appendingPathComponent("kopya")
        } else {
            calismaKlasoru = isKlasoru.appendingPathComponent("kopya")
        }
        let taban = klasor.appendingPathComponent("kopyalar").appendingPathComponent(is_.proje)
        let arastirmaProjesi = Self.arastirmaMi(is_.proje)
        // Yalnız araştırma işçisi AraştırmaAlanı'na yazabilir (başka gerçek klasöre değil)
        let arastirmaYazar = arastirmaProjesi || is_.rol == .arastirma
        let hazirHata = await Self.arkaPlanda { () -> String? in
            let fm = FileManager.default
            try? fm.createDirectory(at: isKlasoru, withIntermediateDirectories: true)
            if arastirmaProjesi {
                // Kod kopyası yok: işçi boş bir çalışma klasöründen AraştırmaAlanı'na yazar
                try? fm.createDirectory(at: calismaKlasoru, withIntermediateDirectories: true)
            } else if is_.sonra == nil {
                try? fm.removeItem(at: calismaKlasoru)   // yarıda kalmış eski deneme
                guard fm.fileExists(atPath: taban.path) else { return "Proje kopyası yok" }
                let s = Self.komut("/bin/cp", ["-c", "-R", taban.path, calismaKlasoru.path])
                if s.kod != 0 { return "Kopya klonlanamadı: \(s.cikti.prefix(200))" }
            }
            return nil
        }
        if let hazirHata {
            isGuncelle(id) { $0.durum = .basarisiz; $0.hata = hazirHata; $0.bitis = .now }
            log("Başlatılamadı: \(hazirHata)", is: id)
            return
        }

        // İşçi başına dolar tavanı: tek bir işçinin kontrolden çıkmasına karşı güvenlik payı (ekranda gösterilmez)
        let butce = max(0.4, c.butce * Self.tavan(is_.rol))
        let kalanSure = c.sabah.timeIntervalSinceNow - 15 * 60
        let oturum = UUID().uuidString
        isGuncelle(id) { $0.oturum = oturum }

        let model = is_.rol == .gorev ? ayar.yoneticiModeli : ayar.isciModeli
        log("Başladı: \(is_.rol.ad) / \(is_.proje) — \(is_.baslik) (\(model)\(is_.sonra.map { ", \($0) işinin kopyasında" } ?? "")).", is: id)
        let istek = Self.isciIstegi(is_, calisma: c, isKlasoru: isKlasoru, calismaKlasoru: calismaKlasoru)
        var s = await Self.claude(istek: istek, sistem: Self.isciSistemi(is_, isKlasoru: isKlasoru),
                                  model: is_.rol == .gorev ? ayar.yoneticiModeli : ayar.isciModeli,
                                  cwd: calismaKlasoru, ekDizinler: [isKlasoru] + (arastirmaYazar ? [Paths.arastirma] : []), sema: Self.isciSemasi,
                                  butce: butce * 1.25, zamanAsimi: max(300, min(Self.sure(is_.rol), kalanSure)),
                                  gece: klasor,
                                  gunluk: isKlasoru.appendingPathComponent("gunluk.txt"),
                                  oturum: oturum, pidDosyasi: isKlasoru.appendingPathComponent("pid"),
                                  surecler: surecler, arastirmaYazabilir: arastirmaYazar, olay: isciOlayi(id), kullanim: kullanimOlayi())
        // Yapısal çıktı verilemediyse (şema uyuşmazlığı) aynı oturumu bir kez sürdürüp yalnız sonucu iste
        if !s.basarili, !durdurIstendi, !s.limit, s.hata?.contains("structured_output") == true || s.hata == "error_max_turns" {
            log("Sonucunu şemaya uygun veremedi (\(s.hata ?? "")); oturum bir kez sürdürülüp yalnız sonuç isteniyor.", is: id)
            let ek = await Self.claude(istek: "Çalışman bitti. Şimdi yalnızca bulgularını şemaya tam uyan yapısal çıktı olarak ver; yeni araştırma yapma. onem ve derleme alanlarında yalnız ASCII kodları kullan (yuksek, orta, dusuk; basarili, basarisiz, denenmedi).",
                                       sistem: Self.isciSistemi(is_, isKlasoru: isKlasoru),
                                       model: is_.rol == .gorev ? ayar.yoneticiModeli : ayar.isciModeli,
                                       cwd: calismaKlasoru, ekDizinler: [isKlasoru] + (arastirmaYazar ? [Paths.arastirma] : []), sema: Self.isciSemasi,
                                       butce: max(0.3, butce * 0.2), zamanAsimi: 600,
                                       gece: klasor,
                                       gunluk: isKlasoru.appendingPathComponent("gunluk.txt"),
                                       oturum: oturum, pidDosyasi: isKlasoru.appendingPathComponent("pid"),
                                       surecler: surecler, devam: true, arastirmaYazabilir: arastirmaYazar,
                                       olay: isciOlayi(id), kullanim: kullanimOlayi())
            s.maliyet += ek.maliyet
            s.token += ek.token
            if ek.basarili { s.basarili = true; s.yapisalVeri = ek.yapisalVeri; s.hata = nil }
        }

        // Yama: kopyadaki tüm değişiklikler (gece-taban'a göre)
        let profil = Self.profil(klasor)
        let yamaSatir = await Self.arkaPlanda { Self.yamaCikar(calismaKlasoru, hedef: isKlasoru.appendingPathComponent("yama.diff"), profil: profil) }
        if is_.sonra != nil, let s = is_.sonra, let yamaSatir {
            // İnceleme yamayı düzelttiyse görevin yaması da güncel olsun
            try? FileManager.default.removeItem(at: klasor.appendingPathComponent("isler/\(s)/yama.diff"))
            try? FileManager.default.copyItem(at: isKlasoru.appendingPathComponent("yama.diff"),
                                              to: klasor.appendingPathComponent("isler/\(s)/yama.diff"))
            isGuncelle(s) { $0.yamaSatir = yamaSatir }
        }

        var bulgular: [[String: Any]] = []
        var ozet = s.yapisal?["ozet"] as? String
        if let b = s.yapisal?["bulgular"] as? [[String: Any]] { bulgular = b }
        if ozet == nil, let notlar = try? String(contentsOf: isKlasoru.appendingPathComponent("notlar.md"), encoding: .utf8),
           !notlar.isEmpty {
            // Bütçe ya da süre dolduysa ilerledikçe tuttuğu notlar
            ozet = String(notlar.prefix(4000))
        }
        let kayit: [String: Any] = ["ozet": ozet ?? "", "bulgular": bulgular, "derleme": Self.derlemeAdi(s.yapisal?["derleme"] as? String) ?? ""]
        if let veri = try? JSONSerialization.data(withJSONObject: kayit, options: [.prettyPrinted]) {
            try? veri.write(to: isKlasoru.appendingPathComponent("sonuc.json"))
        }

        if s.limit { limitDoldu = true; guncelle { $0.not = "Kullanım limiti doldu; yeni iş başlatılmıyor" } }
        // Durdurulan işin kurtarılan notları rapora girer ama iş "bitti" sayılmaz
        let basarili = s.basarili || (ozet != nil && !durdurIstendi)
        isGuncelle(id) { i in
            i.bitis = .now
            i.maliyet = s.maliyet
            i.token = s.token
            i.ozet = ozet.map { String($0.prefix(600)) }
            i.derleme = Self.derlemeAdi(s.yapisal?["derleme"] as? String)
            if is_.sonra == nil { i.yamaSatir = yamaSatir }
            i.durum = basarili ? .bitti : .basarisiz
            i.hata = basarili ? (s.basarili ? nil : s.hata) : (self.durdurIstendi ? "Durduruldu" : s.hata ?? "Sonuç yok")
        }
        guncelle { $0.harcanan += s.maliyet; $0.token += s.token }
        let sure = Int(Date.now.timeIntervalSince(calisma?.isler.first { $0.id == id }?.baslangic ?? .now) / 60)
        let pay = calisma?.oturumPayi(s.maliyet).map { ", ≈\(oturumYuzdesi($0)) oturum" } ?? ""
        if basarili {
            var parca = ["\(bulgular.count) bulgu"]
            if let y = yamaSatir { parca.append("\(y) satır değişiklik") }
            if let d = Self.derlemeAdi(s.yapisal?["derleme"] as? String) { parca.append("derleme \(d)") }
            if !s.basarili { parca.append("yapısal sonuç yerine notlar kurtarıldı") }
            log("Bitti (\(sure) dk\(pay)): \(parca.joined(separator: ", ")).", is: id)
        } else {
            log("Başarısız (\(sure) dk\(pay)): \(durdurIstendi ? "durduruldu" : s.hata ?? "sonuç yok").", is: id)
        }
        if s.limit { log("Kullanım limitine takıldı; yeni iş başlatılmıyor.", is: id) }
    }

    // MARK: - Planlama

    private func planla(tur: Int) async {
        guard let klasor, let c = calisma, !c.projeler.isEmpty else { return }
        guncelle { $0.not = tur == 1 ? "Gece planlanıyor" : "İlk turun bulgularına göre takip işleri planlanıyor" }

        let kod = Self.kodProjeleri(c)
        // Yalnız sohbetten gelen araştırmalar varsa planlanacak bir şey yok
        if tur == 1, c.gorev == nil, kod.isEmpty {
            guncelle { $0.not = nil }
            log("Yalnız sohbetten gelen araştırmalar var; planlama gerekmiyor.")
            return
        }
        // Tek projede görev: planlayıcıya gerek yok
        if tur == 1, let g = c.gorev, kod.count == 1 {
            let p = kod[0]
            guncelle { c in
                c.isler += [
                    GeceIsi(id: "t1-1", rol: .gorev, proje: p, baslik: String(g.prefix(80)), talimat: g),
                    GeceIsi(id: "t1-2", rol: .inceleme, proje: p, baslik: "Görevin gözden geçirilmesi",
                            talimat: Self.incelemeTalimati,
                            sonra: "t1-1"),
                ]
                c.not = nil
            }
            log("Görev tek projede: görev ve onu gözden geçirecek inceleme işi doğrudan sıraya alındı.")
            return
        }

        let istek = Self.planIstegi(c, tur: tur, klasor: klasor, sinir: c.oturumSiniri ?? ayar.oturumSiniri, isciModeli: ayar.isciModeli)
        let butce = min(2.5, max(0.5, c.butce * 0.1))
        let oturum = UUID().uuidString
        log("Yönetici (\(ayar.yoneticiModeli)) projeleri inceleyip \(tur == 1 ? "geceyi" : "takip işlerini") planlıyor.")
        let s = await Self.claude(istek: istek, sistem: Self.yoneticiSistemi, model: ayar.yoneticiModeli,
                                  cwd: klasor, ekDizinler: [], sema: Self.planSemasi, butce: butce,
                                  zamanAsimi: 25 * 60, gece: klasor,
                                  gunluk: klasor.appendingPathComponent("plan-\(tur).txt"), oturum: oturum,
                                  pidDosyasi: klasor.appendingPathComponent("plan.pid"), surecler: surecler,
                                  olay: isciOlayi("plan"), kullanim: kullanimOlayi())
        guncelle { $0.harcanan += s.maliyet; $0.token += s.token }
        if s.limit { limitDoldu = true }

        guard let liste = s.yapisal?["isler"] as? [[String: Any]], !liste.isEmpty else {
            guncelle { $0.not = "Plan çıkarılamadı: \(s.hata ?? "boş plan")" }
            log("Plan çıkarılamadı: \(s.hata ?? "boş plan").")
            return
        }
        if let d = s.yapisal?["dusunce"] as? String {
            try? d.write(to: klasor.appendingPathComponent("plan-\(tur)-dusunce.md"), atomically: true, encoding: .utf8)
        }
        let enFazla = tur == 1 ? max(3, min(10, Int(c.butce / 1.5))) : 4
        var yeniler: [GeceIsi] = []
        for (n, m) in liste.prefix(enFazla).enumerated() {
            guard let rolHam = m["rol"] as? String, let rol = GeceIsi.Rol(rawValue: rolHam),
                  let proje = m["proje"] as? String, c.projeler.contains(proje),
                  let baslik = m["baslik"] as? String, let talimat = m["talimat"] as? String else { continue }
            var sonra: String?
            if let no = m["sonra"] as? Int, no >= 1, no <= n { sonra = "t\(tur)-\(no)" }
            yeniler.append(GeceIsi(id: "t\(tur)-\(n + 1)", rol: rol, proje: proje, baslik: baslik, talimat: talimat, sonra: sonra))
        }
        // Atlanan maddeler yüzünden kopan bağımlılıkları temizle
        let kimlikler = Set(yeniler.map(\.id))
        for i in yeniler.indices where yeniler[i].sonra.map({ !kimlikler.contains($0) }) == true { yeniler[i].sonra = nil }
        guncelle { $0.isler += yeniler; $0.not = nil }
        log("Plan hazır: \(yeniler.count) iş sıraya alındı.")
        for y in yeniler {
            log("Planlandı: \(y.rol.ad) / \(y.proje) — \(y.baslik)\(y.sonra.map { " (\($0) bittikten sonra)" } ?? "").", is: y.id)
        }
    }

    // MARK: - Rapor

    private func raporYaz() async {
        guard let klasor, let c = calisma else { return }
        guncelle { $0.not = "Sabah raporu yazılıyor" }
        var isler: [[String: Any]] = []
        for is_ in c.isler where is_.durum == .bitti || is_.ozet != nil {
            let sonuc = (try? Data(contentsOf: klasor.appendingPathComponent("isler/\(is_.id)/sonuc.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            isler.append(["isId": is_.id, "rol": is_.rol.rawValue, "proje": is_.proje, "baslik": is_.baslik,
                          "talimat": is_.talimat, "yamaSatir": is_.yamaSatir ?? 0, "derleme": is_.derleme ?? "",
                          "ozet": sonuc["ozet"] ?? is_.ozet ?? "", "bulgular": sonuc["bulgular"] ?? []])
        }
        guard !isler.isEmpty else {
            log("Tamamlanan iş olmadığı için rapor boş.")
            guncelle { $0.rapor = GeceRaporu(ozet: "Bu gece tamamlanan iş olmadı; ayrıntılar işler listesinde.", oneriler: []) }
            return
        }
        let veri = (try? JSONSerialization.data(withJSONObject: isler, options: [.prettyPrinted]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let istek = """
        Gece işçilerinin sonuçları aşağıda (JSON). Bunlardan kullanıcının sabah okuyacağı raporu çıkar.

        Kurallar:
        - Tekrarları birleştir, önemsizleri at. En fazla 12 öneri; en önemliler başta.
        - "sorgu" türünden en fazla 3 madde; yalnız kanıtı güçlü olanlar. Ton saygılı ve meraklı, suçlayıcı değil.
        - Yaması olan bir işin önerisinde isId alanını o işin kimliğiyle doldur (yamaSatir > 0 olanlar). Yaması yoksa isId boş kalsın.
        - "gorev" türü yalnız kullanıcının verdiği görevin sonucu içindir.
        - Derlemesi başarısız olan bir deneyi "işe yaradı" diye sunma; ne öğrenildiğini yaz.
        - ozet: 2-4 cümle, gecenin en önemli sonucu ilk cümlede.
        - Daha önce reddedilen öneriler (tekrarlama): \(Self.reddedilenler().map { "\($0.proje): \($0.baslik)" }.joined(separator: "; "))
        - Türkçe yaz, Türkçe karakterleri (ş, ç, ö, ü, ğ, ı, İ) mutlaka koru.

        \(veri)
        """
        log("Sabah raporu yazılıyor (\(isler.count) işin sonucu, \(ayar.yoneticiModeli)).")
        var rapor: GeceRaporu?
        if !limitDoldu, let s = try? await ClaudeRunner.calistir(istek: istek, model: ayar.yoneticiModeli,
                                                                sema: Self.raporSemasi, zamanAsimi: 600),
           let y = s.yapisal {
            rapor = Self.raporCoz(y, gecerliIsler: Dictionary(uniqueKeysWithValues: c.isler.map { ($0.id, $0) }),
                                  gorevVar: c.gorev != nil)
        }
        // Rapor yazılamazsa (limit, hata): işçilerin bulgularını doğrudan listele
        if rapor == nil {
            rapor = Self.duzRapor(isler, c)
            log("Rapor yazıcısı çalışamadı; işçilerin bulguları olduğu gibi listelendi.")
        } else {
            log("Rapor hazır: \(rapor?.oneriler.count ?? 0) madde, \(rapor?.oneriler.filter { $0.isId != nil }.count ?? 0) tanesi uygulanabilir yamalı.")
        }
        guncelle { $0.rapor = rapor; $0.not = nil }
        if let r = rapor {
            try? Self.markdown(r, c).write(to: klasor.appendingPathComponent("rapor.md"), atomically: true, encoding: .utf8)
        }
    }

    private static func raporCoz(_ y: [String: Any], gecerliIsler: [String: GeceIsi], gorevVar: Bool) -> GeceRaporu? {
        guard let ozet = y["ozet"] as? String, let liste = y["oneriler"] as? [[String: Any]] else { return nil }
        let oneriler: [GeceOnerisi] = liste.enumerated().compactMap { n, m in
            guard var t = (m["tur"] as? String).flatMap(GeceOnerisi.Tur.init(rawValue:)),
                  let baslik = m["baslik"] as? String, let aciklama = m["aciklama"] as? String else { return nil }
            if t == .gorev && !gorevVar { t = .iyilestirme }
            var isId = m["isId"] as? String
            var proje = m["proje"] as? String ?? ""
            // Yamalı maddede proje adı modelden değil işin kaydından gelir ("Uygula" o klasöre yazar)
            if let i = isId, let is_ = gecerliIsler[i] { proje = is_.proje }
            // "Uygula" yalnız kopyada denenmiş değişikliği sunan maddelerde
            if let i = isId, (gecerliIsler[i]?.yamaSatir ?? 0) == 0 || !(t == .iyilestirme || t == .gorev) { isId = nil }
            return GeceOnerisi(id: "o\(n + 1)", tur: t, proje: proje, baslik: baslik,
                               aciklama: aciklama, kanit: (m["kanit"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                               onem: onemAdi(m["onem"] as? String), isId: isId)
        }
        return GeceRaporu(ozet: ozet, oneriler: oneriler)
    }

    private static func duzRapor(_ isler: [[String: Any]], _ c: GeceCalismasi) -> GeceRaporu {
        var oneriler: [GeceOnerisi] = []
        for is_ in isler {
            let isId = is_["isId"] as? String
            let yamali = (is_["yamaSatir"] as? Int ?? 0) > 0
            for b in is_["bulgular"] as? [[String: Any]] ?? [] {
                guard let t = (b["tur"] as? String).flatMap(GeceOnerisi.Tur.init(rawValue:)),
                      let baslik = b["baslik"] as? String else { continue }
                oneriler.append(GeceOnerisi(id: "o\(oneriler.count + 1)", tur: t, proje: is_["proje"] as? String ?? "",
                                            baslik: baslik, aciklama: b["aciklama"] as? String ?? "",
                                            kanit: b["kanit"] as? String, onem: onemAdi(b["onem"] as? String),
                                            isId: yamali && (t == .iyilestirme || t == .gorev) ? isId : nil))
            }
        }
        return GeceRaporu(ozet: "Rapor yazıcısı çalışamadı; işçilerin bulguları olduğu gibi listelendi.", oneriler: oneriler)
    }

    private static func markdown(_ r: GeceRaporu, _ c: GeceCalismasi) -> String {
        var m = "# Gece raporu — \(Tarih.uzun.string(from: c.baslangic))\n\n\(r.ozet)\n"
        for t in GeceOnerisi.Tur.allCases {
            let l = r.oneriler.filter { $0.tur == t }
            guard !l.isEmpty else { continue }
            m += "\n## \(t.ad)\n"
            for o in l {
                m += "\n### \(o.baslik) (\(o.proje), \(o.onem))\n\(o.aciklama)\n"
                if let k = o.kanit { m += "\nKanıt: \(k)\n" }
                if let i = o.isId { m += "\nYama: isler/\(i)/yama.diff\n" }
            }
        }
        return m
    }

    // MARK: - Sabah kararları

    /// Sabah saati geldiyse ve rapor hazırsa bir kez bildir (Mac başında değilsen telefona da gider)
    func sabahKontrol() {
        guard let c = calisma, !c.bildirildi, c.durum == .bitti || c.durum == .hata, Date.now >= c.sabah else { return }
        let icerik = UNMutableNotificationContent()
        icerik.title = "Gece raporu hazır"
        let sayi = c.rapor?.oneriler.count ?? 0
        icerik.body = c.rapor.map { "\(sayi) madde. \($0.ozet)" } ?? (c.not ?? "Gece tamamlanamadı.")
        icerik.userInfo = ["sekme": Sekme.gece.rawValue]
        Bildirim.gonder(icerik, id: "gece-\(c.id)")
        guncelle { $0.bildirildi = true }
        log("Sabah bildirimi gönderildi.")
    }

    func yama(_ isId: String, gece: String) -> String {
        let url = Self.kok.appendingPathComponent(gece).appendingPathComponent("isler/\(isId)/yama.diff")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    /// Önerinin yamasını gerçek projeye uygular (yalnız kullanıcının onayıyla çağrılır). Hata metni döner.
    func uygula(_ oneriId: String, gece: String) async -> String? {
        guard var g = gece == calisma?.id ? calisma : Self.oku(gece),
              let i = g.rapor?.oneriler.firstIndex(where: { $0.id == oneriId }),
              let o = g.rapor?.oneriler[i], let isId = o.isId else { return "Öneri bulunamadı." }
        // Proje, yamayı üreten işin kaydından; gecenin seçili projelerinden biri ve düz bir klasör adı olmalı
        guard let projeAdi = g.isler.first(where: { $0.id == isId })?.proje, g.projeler.contains(projeAdi),
              !projeAdi.contains("/"), !projeAdi.hasPrefix("."), !isId.contains("/") else { return "Geçersiz proje." }
        let yama = Self.kok.appendingPathComponent(gece).appendingPathComponent("isler/\(isId)/yama.diff")
        let proje = Paths.projeler.appendingPathComponent(projeAdi)
        guard proje.standardizedFileURL.path.hasPrefix(Paths.projeler.standardizedFileURL.path + "/") else { return "Geçersiz proje." }
        let hata = await Self.arkaPlanda { () -> String? in
            guard FileManager.default.fileExists(atPath: yama.path) else { return "Yama dosyası yok." }
            let git = FileManager.default.fileExists(atPath: proje.appendingPathComponent(".git").path)
            let kontrol = Self.komut("/usr/bin/git", ["-C", proje.path, "apply", "--check", "--whitespace=nowarn", yama.path])
            if kontrol.kod == 0 {
                let s = Self.komut("/usr/bin/git", ["-C", proje.path, "apply", "--whitespace=nowarn", yama.path])
                return s.kod == 0 ? nil : String(s.cikti.prefix(400))
            }
            // Proje gece boyunca değiştiyse üç yönlü birleştirme dene (yalnız git deposunda)
            guard git else { return "Yama artık temiz uygulanmıyor:\n\(kontrol.cikti.prefix(400))" }
            let s = Self.komut("/usr/bin/git", ["-C", proje.path, "apply", "--3way", "--whitespace=nowarn", yama.path])
            return s.kod == 0 ? nil : "Çakışma var; çakışan dosyalarda <<<<<<< işaretleri bırakıldı:\n\(s.cikti.prefix(400))"
        }
        g.rapor?.oneriler[i].karar = hata == nil ? .uygulandi : nil
        g.rapor?.oneriler[i].kararNotu = hata
        kaydetGece(g)
        if hata == nil { Memory.gunlugeEkle("Gece Ajanı önerisi uygulandı (\(o.proje)): \(o.baslik)") }
        log(hata == nil ? "Uygulandı: \(o.baslik) → \(projeAdi) (yama \(isId))." : "Uygulanamadı: \(o.baslik) — \(hata ?? "")",
            is: isId, gece: gece)
        return hata
    }

    func reddet(_ oneriId: String, gece: String) {
        guard var g = gece == calisma?.id ? calisma : Self.oku(gece),
              let i = g.rapor?.oneriler.firstIndex(where: { $0.id == oneriId }), let o = g.rapor?.oneriler[i] else { return }
        g.rapor?.oneriler[i].karar = .reddedildi
        kaydetGece(g)
        log("Reddedildi (bir daha önerilmeyecek): \(o.baslik).", gece: gece)
        var l = Self.reddedilenler()
        l.append(Reddedilen(proje: o.proje, baslik: o.baslik, tarih: .now))
        JSONDosya.yaz(Self.reddedilenlerDosyasi, Array(l.suffix(200)))
    }

    /// Öneriyi sohbete taşır
    func konus(_ oneriId: String, gece: String) {
        guard let g = gece == calisma?.id ? calisma : Self.oku(gece),
              let o = g.rapor?.oneriler.first(where: { $0.id == oneriId }) else { return }
        var m = "Gece Ajanı şunu yazdı (\(o.proje), \(o.tur.ad.lowercased())): \(o.baslik)\n\n\(o.aciklama)"
        if let k = o.kanit { m += "\n\nKanıt: \(k)" }
        if let i = o.isId { m += "\n\nYama: \(Self.kok.path)/\(gece)/isler/\(i)/yama.diff" }
        m += "\n\nBunu konuşalım: ne düşünüyorsun?"
        log("Sohbete taşındı: \(o.baslik).", gece: gece)
        AppState.shared.sekme = .sohbet
        AppState.shared.gonder(m)
    }

    /// Arşivlenmekte olan geceler (düğmede bekleme göstergesi)
    @Published private(set) var arsivlenenler: Set<String> = []

    /// "Özetle ve Arşivle": gecenin kısa özetini çıkarır (hafızaya da yazar), geceyi arşive alır ve disk yeri
    /// kaplayan kopyaları siler. Rapor, yamalar, özet ve günlük saklanır. Hata metni döner.
    func arsivle(_ gece: String) async -> String? {
        guard var g = gece == calisma?.id ? calisma : Self.oku(gece) else { return "Gece bulunamadı." }
        if g.aktif { return "Gece sürüyor; önce durdur." }
        if g.arsivlendi != nil { return nil }
        arsivlenenler.insert(gece)
        defer { arsivlenenler.remove(gece) }

        let oneriler = g.rapor?.oneriler ?? []
        let uygulanan = oneriler.filter { $0.karar == .uygulandi }
        let reddedilen = oneriler.filter { $0.karar == .reddedildi }
        let kararsiz = oneriler.filter { $0.karar == nil }
        func liste(_ l: [GeceOnerisi]) -> String {
            l.isEmpty ? "yok" : l.map { "- [\($0.tur.ad), \($0.proje), \($0.onem)] \($0.baslik): \($0.aciklama.prefix(300))" }.joined(separator: "\n")
        }
        let istek = """
        MacAsistan Gece Ajanı'nın bir gecesini, kullanıcının sonradan hatırlayacağı kısa bir arşiv notuna çevir.
        3-6 madde, düz metin, her madde tek cümle. Şunları kapsa: gecenin ne üzerinde çalıştığı ve en önemli sonucu;
        kullanıcının uyguladıkları; reddettikleri; karar vermeden bıraktıklarından sonradan dönmeye değer olanlar (en fazla 2).
        Yorum ya da öneri ekleme. Türkçe yaz, Türkçe karakterleri (ş, ç, ö, ü, ğ, ı, İ) mutlaka koru.
        Dikkat: gecenin bütün değişiklikleri (commit'ler dahil) projelerin yalıtılmış kopyalarında yapıldı. Gerçek projeye yalnız
        "Uygulananlar" listesindekiler geçti. Kopyada yapılanı gerçek projede yapılmış gibi yazma ("kopyada denendi" de).

        Gece: \(GeceAjani.gunAdi(g.id)); projeler: \(g.projeler.joined(separator: ", ")); \(g.gorev.map { "görev: \($0)" } ?? "serbest araştırma")
        Rapor özeti: \(g.rapor?.ozet ?? "rapor yok")
        Uygulananlar:
        \(liste(uygulanan))
        Reddedilenler:
        \(liste(reddedilen))
        Karar verilmeden kalanlar:
        \(liste(kararsiz))
        """
        var ozet = (try? await ClaudeRunner.calistir(istek: istek, model: ayar.isciModeli, zamanAsimi: 180))?.metin
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if ozet?.isEmpty ?? true {
            // Claude'a ulaşılamazsa sayılarla düz özet
            ozet = """
            - \(g.projeler.joined(separator: ", ")) üzerinde \(g.gorev == nil ? "serbest araştırma" : "görev") yapıldı; \(g.isler.filter { $0.durum == .bitti }.count) iş tamamlandı.
            - \(uygulanan.count) öneri uygulandı, \(reddedilen.count) öneri reddedildi, \(kararsiz.count) öneri karar verilmeden arşivlendi.
            """
        }
        let metin = ozet ?? ""

        // Önce kaydet (temizlik yarıda kalsa da arşiv durumu kaybolmasın)
        g.arsivlendi = .now
        g.arsivOzeti = metin
        kaydetGece(g)
        let klasor = Self.kok.appendingPathComponent(gece)
        try? "# Gece arşivi — \(GeceAjani.gunAdi(gece))\n\n\(metin)\n".write(to: klasor.appendingPathComponent("ozet.md"), atomically: true, encoding: .utf8)
        Memory.gunlugeEkle("Gece Ajanı arşivi (\(GeceAjani.gunAdi(gece)), \(g.projeler.joined(separator: ", "))):\n\(metin)")
        log("Özetlendi ve arşivlendi: \(uygulanan.count) uygulandı, \(reddedilen.count) reddedildi, \(kararsiz.count) karar verilmeden kaldı.", gece: gece)

        let bosalan = await Self.arkaPlanda { Self.kopyalariSil(klasor) }
        log("Temizlendi: proje kopyaları ve derleme çıktıları silindi (\(bosalan) MB boşaldı); rapor, yamalar, özet ve günlük saklandı.", gece: gece)
        return nil
    }

    /// Gecenin kopyalarını ve araç önbelleklerini siler; boşalan yeri (MB, APFS klonları paylaşıldığı için yaklaşık) döner
    nonisolated static func kopyalariSil(_ gece: URL) -> Int {
        let fm = FileManager.default
        let once = bosDiskGB
        try? fm.removeItem(at: gece.appendingPathComponent("kopyalar"))
        for is_ in (try? fm.contentsOfDirectory(at: gece.appendingPathComponent("isler"), includingPropertiesForKeys: nil)) ?? [] {
            if is_.lastPathComponent == "_araclar" { try? fm.removeItem(at: is_); continue }
            for alt in ["kopya", "derived"] { try? fm.removeItem(at: is_.appendingPathComponent(alt)) }
            // İşçinin iş klasörüne bıraktığı geçici dosyalar (ör. taşıdığı klasörler); sonuç dosyaları kalır
            let kalanlar: Set<String> = ["yama.diff", "sonuc.json", "gunluk.txt", "notlar.md"]
            for d in (try? fm.contentsOfDirectory(at: is_, includingPropertiesForKeys: nil)) ?? [] where !kalanlar.contains(d.lastPathComponent) {
                try? fm.removeItem(at: d)
            }
        }
        return max(0, Int(((bosDiskGB - once) * 1024).rounded()))
    }

    nonisolated static func gunAdi(_ id: String) -> String {
        let b = DateFormatter(); b.dateFormat = "yyyy-MM-dd_HHmm"
        guard let t = b.date(from: id) else { return id }
        let g = DateFormatter(); g.locale = Locale(identifier: "tr_TR"); g.dateFormat = "d MMMM EEEE"
        return g.string(from: t)
    }

    private func kaydetGece(_ g: GeceCalismasi) {
        JSONDosya.yaz(Self.kok.appendingPathComponent(g.id).appendingPathComponent("calisma.json"), g)
        if calisma?.id == g.id { calisma = g }
        if secili?.id == g.id { secili = g }
    }

    private static func reddedilenler() -> [Reddedilen] {
        JSONDosya.oku(reddedilenlerDosyasi, [Reddedilen].self) ?? []
    }

    // MARK: - Uyanık tutma

    /// Gece boyunca sistem uykusunu engeller (ekran kararabilir). Kapak kapanırsa macOS yine uyutur.
    private func uyanikTut(_ ac: Bool) {
        if ac {
            guard uyanik?.isRunning != true else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
            p.arguments = ["-i", "-s", "-w", "\(ProcessInfo.processInfo.processIdentifier)"]
            try? p.run()
            uyanik = p
            log("Mac'in uyuması engellendi (caffeinate); ekran kararabilir.")
        } else {
            if uyanik != nil { log("Uyku engeli kaldırıldı.") }
            uyanik?.terminate()
            uyanik = nil
        }
    }
}

// MARK: - Dosya işleri, sandbox, süreç

extension GeceAjani {
    /// Kopyaya alınmayan derleme çıktıları. Bağımlılıklar (node_modules, Pods, .venv) kopyalanır: işçi derleyip
    /// test edebilsin; APFS klonu olduğu için ek yer kaplamaz.
    nonisolated static let haricler: Set<String> = [
        ".build", "build", "DerivedData", ".next", ".nuxt", "dist", ".turbo", ".expo", "__pycache__", ".dart_tool",
        ".cache", "coverage", ".parcel-cache", ".svelte-kit",
    ]

    nonisolated static func arkaPlanda<T: Sendable>(_ is_: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in
            DispatchQueue.global(qos: .utility).async { c.resume(returning: is_()) }
        }
    }

    /// APFS klonuyla kopya (dosyalar değişene kadar ek yer kaplamaz)
    nonisolated static func kopyala(_ kaynak: URL, _ hedef: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: hedef, withIntermediateDirectories: true)
        let anahtarlar: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let gezgin = fm.enumerator(at: kaynak, includingPropertiesForKeys: anahtarlar) else { return }
        let kok = kaynak.standardizedFileURL.path
        for case let url as URL in gezgin {
            let d = try? url.resourceValues(forKeys: Set(anahtarlar))
            let goreli = String(url.standardizedFileURL.path.dropFirst(kok.count + 1))
            let hedefUrl = hedef.appendingPathComponent(goreli)
            if d?.isSymbolicLink == true {
                try? fm.copyItem(at: url, to: hedefUrl)
            } else if d?.isDirectory == true {
                if haricler.contains(url.lastPathComponent) { gezgin.skipDescendants(); continue }
                try? fm.createDirectory(at: hedefUrl, withIntermediateDirectories: true)
            } else {
                try? fm.copyItem(at: url, to: hedefUrl)
            }
        }
    }

    /// Kopyayı uzaktan kopar ve o anki hâlini (commit'lenmemişler dahil) "gece-taban" olarak işaretle.
    nonisolated static func tabanHazirla(_ k: URL) -> String? {
        let fm = FileManager.default
        let gitYolu = k.appendingPathComponent(".git")
        var klasorMu: ObjCBool = false
        if fm.fileExists(atPath: gitYolu.path, isDirectory: &klasorMu), !klasorMu.boolValue {
            // Worktree: .git asıl depoyu gösteren bir dosya; asıl depoya dokunmamak için bağımsız depo aç
            try? fm.removeItem(at: gitYolu)
        }
        let git = ["-C", k.path, "-c", "user.name=Gece Ajanı", "-c", "user.email=gece@macasistan.local",
                   "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"]
        if !fm.fileExists(atPath: gitYolu.path) {
            let s = komut("/usr/bin/git", ["-C", k.path, "init", "-q"])
            if s.kod != 0 { return "git init: \(s.cikti.prefix(200))" }
        }
        for uzak in komut("/usr/bin/git", ["-C", k.path, "remote"]).cikti.split(separator: "\n") {
            _ = komut("/usr/bin/git", ["-C", k.path, "remote", "remove", String(uzak)])
        }
        _ = komut("/usr/bin/git", git + ["add", "-A"])
        let s = komut("/usr/bin/git", git + ["commit", "-q", "--no-verify", "--allow-empty", "-m", "gece-taban"])
        if s.kod != 0 { return "git commit: \(s.cikti.prefix(200))" }
        _ = komut("/usr/bin/git", ["-C", k.path, "tag", "-f", "gece-taban"])
        return nil
    }

    /// Kopyadaki değişiklikleri yama dosyasına yazar; değişen satır sayısını döner (değişiklik yoksa nil)
    nonisolated static func yamaCikar(_ k: URL, hedef: URL, profil: String) -> Int? {
        // Kopyanın .git'i işçinin elindeydi: git'i de sandbox içinde ve yapılandırmadan gelen komutlar
        // (fsmonitor, hook, harici diff, textconv) kapalı çalıştır
        let git = ["-C", k.path, "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false",
                   "-c", "core.untrackedCache=false", "-c", "diff.external=", "-c", "core.pager=cat"]
        _ = komut("/usr/bin/git", git + ["add", "-A"], profil: profil)
        let sayi = komut("/usr/bin/git", git + ["diff", "--cached", "--no-ext-diff", "--no-textconv", "--numstat", "gece-taban"],
                         profil: profil).cikti
            .split(separator: "\n").reduce(0) { t, satir in
                let p = satir.split(separator: "\t")
                return t + (p.count >= 2 ? (Int(p[0]) ?? 1) + (Int(p[1]) ?? 0) : 0)
            }
        guard sayi > 0 else { try? FileManager.default.removeItem(at: hedef); return nil }
        let d = komut("/usr/bin/git", git + ["diff", "--cached", "--no-ext-diff", "--no-textconv", "--binary", "gece-taban"],
                      profil: profil)
        try? d.cikti.write(to: hedef, atomically: true, encoding: .utf8)
        return sayi
    }

    nonisolated static func komut(_ yol: String, _ arg: [String], profil: String? = nil) -> (kod: Int32, cikti: String) {
        let p = Process()
        if let profil {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            p.arguments = ["-p", profil, yol] + arg
            var env = ProcessInfo.processInfo.environment
            env["GIT_CONFIG_NOSYSTEM"] = "1"
            env["GIT_CONFIG_GLOBAL"] = "/dev/null"
            p.environment = env
        } else {
            p.executableURL = URL(fileURLWithPath: yol)
            p.arguments = arg
        }
        let boru = Pipe()
        p.standardOutput = boru
        p.standardError = boru
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let veri = boru.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: veri, as: UTF8.self))
    }

    /// İşçilerin çalıştığı macOS sandbox profili
    nonisolated static func profil(_ gece: URL, arastirma: Bool = false) -> String {
        let h = Paths.home.path
        func kac(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        // Gece klasöründe yalnız işlerin klasörleri yazılabilir; taban kopyalar ve calisma.json işçiye kapalı.
        // Ortak araç önbellekleri (~/Library/Developer, ~/.npm, ~/.gradle…) ve ~/.claude'un ayar, hafıza,
        // shell-snapshots gibi kısımları gündüz oturumlarında ve derlemelerde kilitsiz kullanıldığı için kapalı;
        // araçlar önbelleklerini isler/_araclar altına yazar (ortamDegiskenleri)
        let isler = gece.appendingPathComponent("isler").path
        // SwiftPM manifest tanılama (.dia) dosyalarını sabit olarak buraya yazıyor; önbellek veritabanı kapalı kalır
        let arastirmaYolu = Paths.arastirma.path
        let yazilabilir = (arastirma ? [arastirmaYolu] : []) + [isler, "\(h)/.claude/todos", "\(h)/.claude/statsig", "\(h)/.claude/debug",
                           "\(h)/Library/Caches/org.swift.swiftpm/manifests/ManifestLoading"]
        // ~/.claude/projects altında yalnız bu gecenin oturum kayıtları
        let oturumlar = "^" + NSRegularExpression.escapedPattern(for: "\(h)/.claude/projects/\(claudeKlasorAdi(gece.path))")
        // Kimlik bilgileri, çerezler, posta (.env kullanıcının isteğiyle okunabilir kalır)
        let gizli = [".ssh", ".aws", ".gnupg", ".docker", ".kube", ".config/gh", ".config/gcloud", ".azure",
                     ".macasistan/apns", "Library/Cookies", "Library/Safari", "Library/Mail", "Library/Messages",
                     "Library/Application Support/Google/Chrome", "Library/Application Support/Firefox",
                     "Library/Application Support/Arc"].map { "(subpath \"\(kac("\(h)/\($0)"))\")" }
        let gizliDosya = [".netrc", ".npmrc", ".git-credentials", ".pypirc", ".macasistan/uzak.json",
                          ".macasistan/push-kuyrugu.json"].map { "(literal \"\(kac("\(h)/\($0)"))\")" }
        return """
        (version 1)
        (allow default)
        ; Ev klasörüne ve paket yöneticisi dizinlerine yazma kapalı
        (deny file-write* (subpath "\(kac(h))") (subpath "/opt/homebrew") (subpath "/usr/local") (subpath "/Applications"))
        (allow file-write*
          \(yazilabilir.map { "(subpath \"\(kac($0))\")" }.joined(separator: "\n  "))
          (regex #"\(oturumlar)"))
        (deny file-write* (regex #"^\(NSRegularExpression.escapedPattern(for: isler))/[^/]+/(pid|yama\\.diff|sonuc\\.json)$"))
        \(arastirma ? """
        ; AraştırmaAlanı: yeni dosya yazılır ve düzenlenir, mevcutlar silinemez. Orada açılan Claude Code terminallerini
        ; etkileyen denetim dosyaları (.claude/, .mcp.json, .git, .vscode, .envrc… ve her düzeydeki CLAUDE.md) yazılamaz
        (deny file-write-unlink (subpath "\(kac(arastirmaYolu))"))
        ; Claude'un yazma aracının geçici dosyaları (ad.tmp.<pid>.<hex>) silinebilsin, artık kalmasın
        (allow file-write-unlink (regex #"^\(NSRegularExpression.escapedPattern(for: arastirmaYolu))/.*\\.tmp\\.[0-9]+\\.[0-9a-f]+$"))
        (deny file-write* (regex #"^\(NSRegularExpression.escapedPattern(for: arastirmaYolu))(/.*)?/\\.[^/]+(/|$)")
          (regex #"^\(NSRegularExpression.escapedPattern(for: arastirmaYolu))(/.*)?/(CLAUDE|AGENTS)(\\.local)?\\.md$"))
        """ : "")
        ; Claude Code hafıza notları gündüz oturumlarına bağlam olarak girer: yazılamaz
        (deny file-write* (regex #"^\(NSRegularExpression.escapedPattern(for: h))/\\.claude/projects/[^/]+/memory(/|$)"))
        ; Gizli anahtarlar okunamaz
        (deny file-read*
          \((gizli + gizliDosya).joined(separator: "\n  ")))
        ; Başka süreçlere sinyal (kill) ve uygulamalara Apple Event yok; tmux oturumlarına bağlanamaz
        (deny signal (target others))
        (deny appleevent-send)
        (deny process-exec (literal "/usr/bin/osascript") (literal "/usr/bin/osacompile") (literal "/usr/bin/open")
          (literal "/usr/bin/shortcuts") (literal "/usr/bin/automator"))
        (deny network-outbound (remote unix-socket (path-regex #"^/private/tmp/tmux-")))
        """
    }

    /// Araç önbelleklerini gecenin klasörüne yönlendirir (ev klasöründeki ortak önbellekler sandbox'ta kapalı)
    nonisolated static func ortamDegiskenleri(_ gece: URL) -> [String: String] {
        let a = gece.appendingPathComponent("isler/_araclar").path
        return ["XDG_CACHE_HOME": "\(a)/cache", "npm_config_cache": "\(a)/npm", "npm_config_store_dir": "\(a)/pnpm",
                "YARN_CACHE_FOLDER": "\(a)/yarn", "BUN_INSTALL_CACHE_DIR": "\(a)/bun", "GRADLE_USER_HOME": "\(a)/gradle",
                "CP_HOME_DIR": "\(a)/cocoapods", "PIP_CACHE_DIR": "\(a)/pip", "CLANG_MODULE_CACHE_PATH": "\(a)/clang",
                "SWIFTPM_CACHE_DIR": "\(a)/swiftpm", "GOMODCACHE": "\(a)/go", "CARGO_HOME": "\(a)/cargo"]
    }

    /// Claude Code izin kuralları: dışarıya yazan, deploy eden ya da sistemi değiştiren komutlar
    nonisolated static let yasaklar: [String] = [
        "git push", "git remote", "gh", "curl", "wget", "ssh", "scp", "sftp", "rsync", "nc", "telnet",
        "npm publish", "yarn publish", "pnpm publish", "cargo publish", "pod trunk", "twine",
        "supabase", "firebase", "vercel", "netlify", "wrangler", "fly", "heroku", "railway", "eas", "expo publish",
        "fastlane", "xcrun altool", "xcrun notarytool", "psql", "mysql", "mongosh", "redis-cli", "stripe",
        "osascript", "open", "launchctl", "sudo", "kill", "pkill", "killall", "tmux", "caffeinate", "pmset",
        "shutdown", "reboot", "defaults write", "security", "crontab", "brew",
    ].map { "Bash(\($0):*)" }

    /// Akıştaki rate_limit_event: 5 saatlik oturum ve haftalık kullanım (0-1), oturumun yenilenme zamanı
    struct Kullanim: Sendable {
        var bes: Double?
        var hafta: Double?
        var sifirlanma: Date?
        var reddedildi: Bool

        init(_ j: [String: Any]) {
            let bilgi = j["rate_limit_info"] as? [String: Any] ?? [:]
            let pencereler = bilgi["unifiedWindows"] as? [String: Any] ?? [:]
            let besSaat = pencereler["five_hour"] as? [String: Any]
            bes = besSaat?["utilization"] as? Double
            hafta = (pencereler["seven_day"] as? [String: Any])?["utilization"] as? Double
            sifirlanma = (besSaat?["resetsAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
            reddedildi = (bilgi["status"] as? String) == "rejected"
        }
    }

    /// Güncel kullanımı ölçer: araçsız tek bir haiku çağrısı (maliyeti ihmal edilebilir), akıştaki ilk kullanım olayı
    nonisolated static func kullanimOlc() async -> Kullanim? {
        guard let claude = ClaudeRunner.yol else { return nil }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: claude)
                p.arguments = ["-p", "--output-format", "stream-json", "--verbose", "--model", "haiku", "--strict-mcp-config",
                               "--setting-sources", "", "--tools", "", "--no-session-persistence", "--max-budget-usd", "0.05"]
                p.currentDirectoryURL = Paths.root
                var env = ProcessInfo.processInfo.environment
                env["MACASISTAN_BRAIN"] = "1"
                p.environment = env
                let girdi = Pipe(), cikti = Pipe()
                p.standardInput = girdi
                p.standardOutput = cikti
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(returning: nil); return }
                try? girdi.fileHandleForWriting.write(contentsOf: Data("Yalnızca tamam yaz.".utf8))
                try? girdi.fileHandleForWriting.close()
                let bekci = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 90, execute: bekci)
                let veri = cikti.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                bekci.cancel()
                let k = veri.split(separator: 0x0A).lazy
                    .compactMap { try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] }
                    .first { $0["type"] as? String == "rate_limit_event" }
                    .map(Kullanim.init)
                cont.resume(returning: k)
            }
        }
    }

    struct Calisma: Sendable {
        var basarili: Bool
        var yapisal: [String: Any]? { yapisalVeri.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        var yapisalVeri: Data?
        var maliyet: Double
        var token: Int
        var hata: String?
        var limit: Bool
    }

    /// Sandbox içinde `claude -p`. Çıktı akış (stream-json) olarak okunur: her araç kullanımı `olay` ile
    /// tek cümle olarak bildirilir, abonelik kullanımı `kullanim` ile (5 saatlik, haftalık, reddedildi mi).
    nonisolated static func claude(istek: String, sistem: String, model: String, cwd: URL, ekDizinler: [URL],
                                   sema: String, butce: Double, zamanAsimi: TimeInterval, gece: URL, gunluk: URL,
                                   oturum: String, pidDosyasi: URL, surecler: SurecListesi, devam: Bool = false,
                                   arastirmaYazabilir: Bool = false,
                                   olay: @escaping @Sendable (String) -> Void = { _ in },
                                   kullanim: @escaping @Sendable (Kullanim) -> Void = { _ in }) async -> Calisma {
        guard let claude = ClaudeRunner.yol else {
            return Calisma(basarili: false, maliyet: 0, token: 0, hata: "claude bulunamadı", limit: false)
        }
        var args = ["-p", profil(gece, arastirma: arastirmaYazabilir), claude, "-p", "--output-format", "stream-json", "--verbose", "--model", model,
                    "--strict-mcp-config", "--setting-sources", "", "--permission-mode", "bypassPermissions",
                    devam ? "--resume" : "--session-id", oturum, "--append-system-prompt", sistem, "--json-schema", sema,
                    "--max-budget-usd", String(format: "%.2f", butce)]
        for d in ekDizinler { args += ["--add-dir", d.path] }
        args += ["--disallowedTools"] + yasaklar

        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
                p.arguments = args
                p.currentDirectoryURL = cwd
                var env = ProcessInfo.processInfo.environment
                env["MACASISTAN_BRAIN"] = "1"
                env["MACASISTAN_GECE"] = "1"
                env["PATH"] = "\(Paths.home.path)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                env.removeValue(forKey: "TMUX")
                env.merge(ortamDegiskenleri(gece)) { $1 }
                p.environment = env
                let girdi = Pipe(), cikti = Pipe()
                if !devam || !FileManager.default.fileExists(atPath: gunluk.path) {
                    FileManager.default.createFile(atPath: gunluk.path, contents: nil)
                }
                let gunlukYazici = try? FileHandle(forWritingTo: gunluk)
                _ = try? gunlukYazici?.seekToEnd()
                p.standardInput = girdi
                p.standardOutput = cikti
                p.standardError = gunlukYazici ?? FileHandle.nullDevice
                do { try p.run() } catch {
                    cont.resume(returning: Calisma(basarili: false, maliyet: 0, token: 0, hata: error.localizedDescription, limit: false))
                    return
                }
                surecler.ekle(p)
                try? "\(p.processIdentifier)".write(to: pidDosyasi, atomically: true, encoding: .utf8)
                DispatchQueue.global().async {
                    try? girdi.fileHandleForWriting.write(contentsOf: Data(istek.utf8))
                    try? girdi.fileHandleForWriting.close()
                }
                let bekci = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + zamanAsimi, execute: bekci)

                // Satır satır oku: tam iz gunluk.txt'ye, cümleler olay'a
                var sonucOlayi: [String: Any]?
                var reddedildi = false
                var tampon = Data()
                let okuyucu = cikti.fileHandleForReading
                while true {
                    let d = okuyucu.availableData
                    if d.isEmpty { break }
                    try? gunlukYazici?.write(contentsOf: d)
                    tampon.append(d)
                    while let nl = tampon.firstIndex(of: 0x0A) {
                        let satir = tampon.subdata(in: tampon.startIndex..<nl)
                        tampon.removeSubrange(tampon.startIndex...nl)
                        guard let j = try? JSONSerialization.jsonObject(with: satir) as? [String: Any] else { continue }
                        switch j["type"] as? String {
                        case "result": sonucOlayi = j
                        case "rate_limit_event":
                            let k = Kullanim(j)
                            if k.reddedildi { reddedildi = true }
                            kullanim(k)
                        default:
                            for c in olayCumleleri(j, cwd: cwd, gece: gece) { olay(c) }
                        }
                    }
                }
                p.waitUntilExit()
                bekci.cancel()
                surecler.cikar(p)
                try? FileManager.default.removeItem(at: pidDosyasi)
                try? gunlukYazici?.close()

                guard let j = sonucOlayi else {
                    let hata = p.terminationReason == .uncaughtSignal ? "Durduruldu ya da süre doldu" : "Çıktı okunamadı (kod \(p.terminationStatus))"
                    cont.resume(returning: Calisma(basarili: false, maliyet: 0, token: 0, hata: hata, limit: reddedildi))
                    return
                }
                let maliyet = j["total_cost_usd"] as? Double ?? 0
                let u = j["usage"] as? [String: Any] ?? [:]
                let token = ["input_tokens", "output_tokens", "cache_creation_input_tokens"].reduce(0) { $0 + (u[$1] as? Int ?? 0) }
                let sonuc = j["result"] as? String ?? ""
                let hataMi = j["is_error"] as? Bool == true
                let kucuk = sonuc.lowercased()
                let limit = reddedildi || (j["api_error_status"] as? Int) == 429
                    || (hataMi && kucuk.contains("limit") && (kucuk.contains("reset") || kucuk.contains("usage")))
                let yapisal = j["structured_output"].flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                cont.resume(returning: Calisma(basarili: !hataMi && yapisal != nil, yapisalVeri: yapisal, maliyet: maliyet,
                                               token: token, hata: hataMi ? String((sonuc.isEmpty ? "\(j["subtype"] ?? "hata")" : sonuc).prefix(300)) : nil,
                                               limit: limit))
            }
        }
    }

    /// Akıştaki bir olayı günlük cümlelerine çevirir (araç kullanımı, kısa notlar, hatalar)
    nonisolated static func olayCumleleri(_ j: [String: Any], cwd: URL, gece: URL) -> [String] {
        func kisa(_ yol: Any?) -> String {
            var y = yol as? String ?? "?"
            for kok in [cwd.path + "/", gece.path + "/", Paths.home.path + "/"] where y.hasPrefix(kok) {
                y = String(y.dropFirst(kok.count)); break
            }
            return y
        }
        // Komut metnindeki uzun klasör yollarını kısalt: çalışma kopyası ".", gece klasörü "gece", ev "~"
        func yollariKisalt(_ s: String) -> String {
            s.replacingOccurrences(of: "cd \(cwd.path) && ", with: "").replacingOccurrences(of: "cd \(cwd.path); ", with: "")
                .replacingOccurrences(of: cwd.path + "/", with: "").replacingOccurrences(of: cwd.path, with: ".")
                .replacingOccurrences(of: gece.path + "/", with: "").replacingOccurrences(of: gece.path, with: "gece")
                .replacingOccurrences(of: Paths.home.path, with: "~")
        }
        func kes(_ s: String, _ n: Int) -> String {
            let t = s.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            return t.count > n ? String(t.prefix(n)) + "…" : t
        }
        let icerik = (j["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        switch j["type"] as? String {
        case "assistant":
            return icerik.compactMap { c -> String? in
                switch c["type"] as? String {
                case "text":
                    let m = kes(c["text"] as? String ?? "", 180)
                    return m.isEmpty ? nil : "Not: \(m)"
                case "tool_use":
                    let g = c["input"] as? [String: Any] ?? [:]
                    switch c["name"] as? String ?? "" {
                    case "Read": return "\(kisa(g["file_path"])) dosyasını okudu."
                    case "Edit", "MultiEdit", "NotebookEdit": return "\(kisa(g["file_path"] ?? g["notebook_path"])) dosyasını düzenledi."
                    case "Write": return "\(kisa(g["file_path"])) dosyasına yazdı."
                    case "Bash": return "Komut çalıştırdı: \(kes(yollariKisalt(g["command"] as? String ?? ""), 140))"
                    case "Grep": return "Kodda \"\(kes(g["pattern"] as? String ?? "", 80))\" aradı."
                    case "Glob": return "\(kes(g["pattern"] as? String ?? "", 80)) desenine uyan dosyaları listeledi."
                    case "WebSearch": return "Web'de aradı: \(kes(g["query"] as? String ?? "", 120))"
                    case "WebFetch": return "Web sayfasını okudu: \(kes(g["url"] as? String ?? "", 120))"
                    case "Task", "Agent": return "Alt ajan başlattı: \(kes(g["description"] as? String ?? "", 100))"
                    case "TodoWrite": return "Yapılacaklar listesini güncelledi."
                    case "StructuredOutput": return "Sonucunu teslim etti."
                    case let ad: return "\(ad) aracını kullandı."
                    }
                default: return nil
                }
            }
        case "user":
            return icerik.compactMap { c in
                guard c["type"] as? String == "tool_result", c["is_error"] as? Bool == true else { return nil }
                let metin = (c["content"] as? String) ?? ((c["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
                // Asıl hata satırı: hata sözcüğü geçen ilk satır, yoksa son satır (çıktının başı çoğu zaman alakasız)
                let satirlar = metin.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && !$0.hasPrefix("Exit code") }
                let anahtar = ["error", "Error", "ERROR", "No such", "not permitted", "denied", "not found", "failed", "Failed", "hata"]
                let secilen = satirlar.first { s in anahtar.contains { s.contains($0) } } ?? satirlar.last ?? metin
                return "Son adım hata verdi: \(kes(yollariKisalt(secilen), 150))"
            }
        default:
            return []
        }
    }

    /// MacAsistan yeniden açıldığında önceki açılıştan kalan işçi süreçlerini durdur
    nonisolated static func yetimleriDurdur(_ gece: URL) {
        let fm = FileManager.default
        var pidler = [gece.appendingPathComponent("plan.pid")]
        for is_ in (try? fm.contentsOfDirectory(at: gece.appendingPathComponent("isler"), includingPropertiesForKeys: nil)) ?? [] {
            pidler.append(is_.appendingPathComponent("pid"))
        }
        for dosya in pidler {
            guard let s = try? String(contentsOf: dosya, encoding: .utf8), let pid = Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
            let ad = komut("/bin/ps", ["-p", "\(pid)", "-o", "command="]).cikti
            if ad.contains("claude") { kill(pid, SIGTERM) }
            try? fm.removeItem(at: dosya)
        }
    }

    /// Bitmiş gecenin derleme çıktılarını sil (kopyalar ve yamalar kalır)
    nonisolated static func derlemeCiktilariniSil(_ gece: URL) {
        let fm = FileManager.default
        for is_ in (try? fm.contentsOfDirectory(at: gece.appendingPathComponent("isler"), includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: is_.appendingPathComponent("derived"))
            for h in ["node_modules", ".build", "DerivedData", "build"] {
                try? fm.removeItem(at: is_.appendingPathComponent("kopya").appendingPathComponent(h))
            }
        }
    }

    /// 3 günden eski gecelerin kopyaları silinir (rapor ve yamalar kalır); 60 günden eskiler tümden silinir
    nonisolated static func eskileriTemizle() {
        let fm = FileManager.default
        for g in (try? fm.contentsOfDirectory(at: kok, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            guard let t = (try? g.resourceValues(forKeys: [.creationDateKey]))?.creationDate,
                  fm.fileExists(atPath: g.appendingPathComponent("calisma.json").path) else { continue }
            let yas = Date.now.timeIntervalSince(t) / 86400
            if yas > 60 { try? fm.removeItem(at: g); continue }
            guard yas > 3 else { continue }
            if let c = JSONDosya.oku(g.appendingPathComponent("calisma.json"), GeceCalismasi.self), c.aktif { continue }
            try? fm.removeItem(at: g.appendingPathComponent("kopyalar"))
            for is_ in (try? fm.contentsOfDirectory(at: g.appendingPathComponent("isler"), includingPropertiesForKeys: nil)) ?? [] {
                try? fm.removeItem(at: is_.appendingPathComponent("kopya"))
                try? fm.removeItem(at: is_.appendingPathComponent("derived"))
            }
        }
    }
}

/// Çalışan işçi süreçleri (durdur düğmesi hepsini sonlandırır)
final class SurecListesi: @unchecked Sendable {
    private let kilit = NSLock()
    private var liste: [Process] = []
    func ekle(_ p: Process) { kilit.lock(); liste.append(p); kilit.unlock() }
    func cikar(_ p: Process) { kilit.lock(); liste.removeAll { $0 === p }; kilit.unlock() }
    func hepsiniDurdur() {
        kilit.lock(); let l = liste; kilit.unlock()
        for p in l where p.isRunning { p.terminate() }
    }
}
