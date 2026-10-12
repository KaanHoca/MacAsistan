import AppKit
import Foundation
import ServiceManagement
import UserNotifications
import WidgetKit

enum Sekme: String, CaseIterable, Identifiable {
    case simdi = "Şimdi", kartlar = "Sorular", sohbet = "Sohbet", gorevler = "Yapılacaklar", ben = "Ben"
    var id: String { rawValue }
    var ikon: String {
        switch self {
        case .simdi: "waveform.path.ecg"
        case .kartlar: "questionmark.bubble"
        case .sohbet: "bubble.left.and.bubble.right"
        case .gorevler: "checklist"
        case .ben: "person.crop.circle"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var sekme: Sekme = .simdi
    @Published private(set) var simdi: AppObserver.Durum?
    @Published private(set) var claudeOturumlari: [ClaudeObserver.Oturum] = []
    @Published var kartlar: [Kart] = []
    @Published var gorevler: [Gorev] = []
    @Published var sohbet: [SohbetMesaji] = []
    @Published private(set) var arsiv: [ArsivSohbet] = []
    @Published private(set) var sohbetBekliyor = false
    @Published private(set) var kartBekliyor: Set<UUID> = []
    @Published private(set) var dusunuyor = false
    @Published private(set) var durumNotu: String?
    @Published private(set) var sonDusunme: Date?
    @Published private(set) var sonHata: String?
    @Published private(set) var erisimIzni = false
    @Published private(set) var hookKurulu = false
    @Published private(set) var bugunProjeler: [(String, Int)] = []
    @Published var ayarlar = Ayarlar()
    @Published private(set) var mailler: [MailObserver.Mail] = []
    @Published private(set) var mailHata: String?
    @Published private(set) var bekciBulgulari: [GitBekci.Bulgu] = []
    @Published private(set) var bekciTariyor = false
    @Published private(set) var sonBekciTarama: Date?
    @Published private(set) var brifingHazirlaniyor = false
    @Published private(set) var kisayolKayitli = false

    private let store: EventStore
    private let katalog = ProjectCatalog()
    private lazy var appObs = AppObserver(katalog: katalog) { [weak self] in self?.ayarlar ?? Ayarlar() }
    private lazy var projObs = ProjectObserver(katalog: katalog)
    private lazy var claudeObs = ClaudeObserver(katalog: katalog)
    private let mailObs = MailObserver()
    private var timerlar: [Timer] = []
    private var yeniOlay = 0
    private var bekleyenBildirim: [Kart] = []
    private var sonWidgetYenileme = Date.distantPast
    private var sonSnapshot: WidgetSnapshot?
    private var sohbetOturum: String?
    private var donusBekleyen: Set<String> = []
    /// Geçmişten devam ettirilen sohbetin arşiv kimliği (tekrar kapanınca aynı kaydın üzerine yazılır)
    private var sohbetArsivId: UUID?
    private let ud = UserDefaults.standard

    var bekleyenKartlar: [Kart] { kartlar.filter { $0.durum == .bekliyor } }
    var acikGorevler: [Gorev] { gorevler.filter { !$0.tamamBugun } }

    private init() {
        Paths.hazirla()
        Memory.hazirla()
        store = EventStore()
    }

    // MARK: - Başlatma

    func baslat() {
        ayarlar = JSONDosya.oku(Paths.ayarlar, Ayarlar.self) ?? Ayarlar()
        JSONDosya.yaz(Paths.ayarlar, ayarlar)
        kartlar = JSONDosya.oku(Paths.kartlar, [Kart].self) ?? []
        gorevler = JSONDosya.oku(Paths.gorevler, [Gorev].self) ?? []
        if let s = JSONDosya.oku(Paths.sohbet, SohbetKaydi.self) {
            sohbet = s.mesajlar
            sohbetOturum = s.oturum
            sohbetArsivId = s.arsivId
        }
        arsiviYukle()
        // Önceki açılışta özetlenemeden kalanları özetle
        for a in arsiv where a.ozet == nil { ozetle(a) }
        sonDusunme = ud.object(forKey: "sonDusunme") as? Date
        durumNotu = ud.string(forKey: "durumNotu")
        erisimIzni = AppObserver.erisimIzniVarMi(sor: false)
        hookKontrol()

        appObs.onOlay = { [weak self] o in self?.kaydet(o) }
        appObs.onDegisim = { [weak self] d in
            guard let self else { return }
            self.simdi = d
            self.bildirimleriTeslimEt()
            self.snapshotGuncelle()
            guard !d.bosta else { return }
            self.sabahKontrol()
            if let p = d.proje { self.projeDonusKontrol(p) }
        }
        projObs.onOlay = { [weak self] o in Task { @MainActor in self?.kaydet(o) } }
        claudeObs.onOlay = { [weak self] o in
            guard let self else { return }
            // Önce dönüş kontrolü: olay kaydedilmeden önceki son hareket ölçülmeli
            if o.tur == "oturum-basladi" || o.tur == "istek", let p = o.proje,
               self.katalog.proje(yol: Paths.projeler.path + "/" + p + "/") != nil {
                self.projeDonusKontrol(p)
            }
            self.kaydet(o)
        }
        claudeObs.onDegisim = { [weak self] in
            guard let self else { return }
            self.claudeOturumlari = self.claudeObs.acikOturumlar
            self.snapshotGuncelle()
        }
        mailObs.onOlay = { [weak self] o in Task { @MainActor in self?.kaydet(o) } }
        mailObs.onDurum = { [weak self] m, h in
            Task { @MainActor in
                self?.mailler = m
                self?.mailHata = h
            }
        }
        mailObs.aktif = { [weak self] in
            // Zamanlayıcıdan ana thread'de çağrılır
            MainActor.assumeIsolated { self?.ayarlar.mailAktif ?? false }
        }
        appObs.baslat()
        projObs.baslat()
        claudeObs.baslat()
        mailObs.baslat()

        GlobalKisayol.shared.eylem = { HizliPanel.degistir() }
        GlobalKisayol.shared.kaydet()
        kisayolKayitli = GlobalKisayol.shared.kayitli

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }

        timerlar = [
            Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.dusunmeKontrol() }
            },
            Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.gorevHatirlat()
                    self?.erisimIzni = AppObserver.erisimIzniVarMi(sor: false)
                    self?.snapshotGuncelle()
                }
            },
        ]
        timerlar.append(Timer.scheduledTimer(withTimeInterval: 3 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.bekciTara() }
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            Task { @MainActor in await self?.bekciTara() }
        }
        kaydet(Olay(kaynak: .sistem, tur: "baslatildi", baslik: "MacAsistan açıldı"))
        snapshotGuncelle(zorla: true)
    }

    func kapat() {
        appObs.durdur()
    }

    func erisimIzniIste() {
        erisimIzni = AppObserver.erisimIzniVarMi(sor: true)
    }

    func mailTara() { mailObs.tara() }

    /// Cevaplanmamış, son 7 günün mailleri (bülten ayıklamasını beyin yapar)
    var cevapBekleyenMail: Int { mailler.filter { !$0.cevaplandi }.count }

    func hookKontrol() {
        let s = Memory.oku(Paths.home.appendingPathComponent(".claude/settings.json"))
        hookKurulu = s.contains("macasistan-hook.sh")
    }

    var acilistaBaslat: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
            objectWillChange.send()
        }
    }

    // MARK: - Olaylar

    private func kaydet(_ o: Olay) {
        store.ekle(o)
        if o.tur != "baslatildi" { yeniOlay += 1 }
    }

    var simdiMetni: String {
        guard let s = simdi else { return "Henüz gözlem yok" }
        if s.bosta { return "Boşta" }
        if let p = s.proje { return "\(s.uygulama) · \(p)" }
        if !s.baslik.isEmpty { return "\(s.uygulama) · \(s.baslik.prefix(40))" }
        return s.uygulama
    }

    func sonOlaylar(saat: Double = 3) -> [Olay] {
        store.olaylar(since: .now.addingTimeInterval(-saat * 3600), limit: 300)
    }

    // MARK: - Widget

    func snapshotGuncelle(zorla: Bool = false) {
        bugunProjeler = store.bugunProjeSureleri()
        var s = WidgetSnapshot()
        s.simdi = simdiMetni
        s.simdiDakika = simdi.map { Int(Date.now.timeIntervalSince($0.basladi) / 60) } ?? 0
        let calisan = claudeOturumlari.filter(\.calisiyor)
        s.claudeOturum = calisan.count
        if let o = claudeOturumlari.first, let istek = o.sonIstek {
            let ilkSatir = istek.split(whereSeparator: \.isNewline).first.map(String.init) ?? istek
            s.sonIstek = "\(o.proje ?? "?"): \(ilkSatir.prefix(80))"
        }
        s.asistanNotu = durumNotu
        s.bekleyen = bekleyenKartlar.count
        s.gorevler = acikGorevler.prefix(5).map(\.baslik)
        s.bugunProjeler = bugunProjeler.prefix(5).map { .init(ad: $0.0, dakika: $0.1) }

        var karsilastir = s; karsilastir.guncellendi = sonSnapshot?.guncellendi ?? s.guncellendi
        guard zorla || karsilastir != sonSnapshot else { return }
        sonSnapshot = s
        SharedStore.save(s)
        if zorla || Date.now.timeIntervalSince(sonWidgetYenileme) > 20 {
            sonWidgetYenileme = .now
            WidgetCenter.shared.reloadTimelines(ofKind: SharedStore.widgetKind)
        }
    }

    // MARK: - Düşünme

    private func dusunmeKontrol() {
        guard !dusunuyor else { return }
        let gecen = Date.now.timeIntervalSince(sonDusunme ?? .distantPast)
        guard gecen >= Double(ayarlar.dusunmeAraligiDk * 60), yeniOlay >= 3 else { return }
        Task { await dusun() }
    }

    private var bugunSorulanSoru: Int {
        kartlar.filter { $0.tur == .soru && Calendar.current.isDateInToday($0.olusturma) }.count
    }

    func dusun() async {
        guard !dusunuyor else { return }
        dusunuyor = true
        sonHata = nil
        defer { dusunuyor = false }
        let baslangic = max(sonDusunme ?? .distantPast, .now.addingTimeInterval(-6 * 3600))
        let olaylar = store.olaylar(since: baslangic, limit: 1500)
        let olaySayisi = yeniOlay
        do {
            let d = try await Brain.dusun(
                olaylar: olaylar, kartlar: kartlar, gorevler: gorevler,
                mailOzeti: ayarlar.mailAktif && !mailler.isEmpty ? MailObserver.ozetMetni(mailler) : nil,
                soruHakki: max(ayarlar.gunlukSoruLimiti - bugunSorulanSoru, 0),
                simdi: simdiMetni, model: ayarlar.dusunmeModeli)
            if !d.gunlukNotu.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { Memory.gunlugeEkle(d.gunlukNotu) }
            Memory.ogrenilenEkle(d.ogrenilenler)
            if !d.durumNotu.isEmpty {
                durumNotu = d.durumNotu
                ud.set(d.durumNotu, forKey: "durumNotu")
            }
            let mevcut = Set(kartlar.map { $0.baslik.lowercased() })
            let yeniler = d.kartlar.filter { !mevcut.contains($0.baslik.lowercased()) }
            kartlar.append(contentsOf: yeniler)
            kartlariKaydet()
            bekleyenBildirim.append(contentsOf: yeniler)
            sonDusunme = .now
            ud.set(sonDusunme, forKey: "sonDusunme")
            yeniOlay = max(yeniOlay - olaySayisi, 0)
            store.ekle(Olay(kaynak: .asistan, tur: "dusundu",
                            baslik: "\(olaylar.count) olay, \(yeniler.count) yeni kart"))
            snapshotGuncelle(zorla: true)
        } catch {
            sonHata = error.localizedDescription
        }
    }

    // MARK: - Bildirimler

    /// Yeni kartları hemen değil, bir sonraki uygulama geçişinde (doğal bir ara) bildirir.
    private func bildirimleriTeslimEt() {
        guard !bekleyenBildirim.isEmpty else { return }
        let kartlar = bekleyenBildirim
        bekleyenBildirim = []
        let sorular = kartlar.filter { $0.tur == .soru }
        let ilk = sorular.first ?? kartlar[0]
        let icerik = UNMutableNotificationContent()
        icerik.title = ilk.tur == .soru ? "MacAsistan bir şey soruyor" : "MacAsistan'ın bir önerisi var"
        icerik.body = ilk.baslik + (kartlar.count > 1 ? " (+\(kartlar.count - 1))" : "")
        icerik.userInfo = ["sekme": Sekme.kartlar.rawValue]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: icerik, trigger: nil))
    }

    private func gorevHatirlat() {
        let simdiSaat = Tarih.saat.string(from: .now)
        var degisti = false
        for i in gorevler.indices {
            let g = gorevler[i]
            guard !g.tamamBugun, let saat = g.saat, saat <= simdiSaat, g.bildirildi != Tarih.bugun else { continue }
            if g.tekrar != "gunluk", let t = g.tarih, t != Tarih.bugun { continue }
            let icerik = UNMutableNotificationContent()
            icerik.title = "Hatırlatma"
            icerik.body = g.baslik
            icerik.sound = .default
            icerik.userInfo = ["sekme": Sekme.gorevler.rawValue]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: g.id.uuidString, content: icerik, trigger: nil))
            gorevler[i].bildirildi = Tarih.bugun
            degisti = true
        }
        if degisti { gorevleriKaydet() }
    }

    // MARK: - Kartlar

    func kartlariKaydet() { JSONDosya.yaz(Paths.kartlar, kartlar) }

    func cevapla(_ kart: Kart, _ cevap: String) {
        guard let i = kartlar.firstIndex(where: { $0.id == kart.id }) else { return }
        kartlar[i].durum = .cevaplandi
        kartlar[i].cevap = cevap
        Memory.cevapKaydet(soru: kart.baslik, cevap: cevap)
        kaydet(Olay(kaynak: .asistan, tur: "cevap", baslik: kart.baslik, detay: cevap))
        kartlariKaydet()
        snapshotGuncelle()
    }

    func onayla(_ kart: Kart) {
        guard let i = kartlar.firstIndex(where: { $0.id == kart.id }) else { return }
        let kart = kartlar[i]   // düzenlenmiş/güncellenmiş son hâl
        kartlar[i].durum = .onaylandi
        konusmayiHafizayaYaz(kart, sonuc: "onaylandı")
        switch kart.tur {
        case .gorev:
            gorevEkle(Gorev(baslik: kart.baslik, tarih: kart.gorevTarih, saat: kart.gorevSaat, kaynak: "asistan"))
        case .oneri:
            if let istek = kart.claudeIstek { Aksiyon.claudeBaslat(proje: kart.proje, istek: istek) }
        case .soru, .bilgi: break
        }
        kaydet(Olay(kaynak: .asistan, tur: "onay", baslik: kart.baslik))
        kartlariKaydet()
        snapshotGuncelle()
    }

    func reddet(_ kart: Kart, neden: String? = nil) {
        guard let i = kartlar.firstIndex(where: { $0.id == kart.id }) else { return }
        let neden = neden?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        kartlar[i].durum = .reddedildi
        kartlar[i].redNedeni = neden
        if let neden, kart.tur != .soru {
            Memory.cevapKaydet(soru: "Önerini reddetti: \(kart.baslik)", cevap: neden)
        }
        konusmayiHafizayaYaz(kartlar[i], sonuc: kart.tur == .soru ? "geçildi" : "reddedildi")
        kaydet(Olay(kaynak: .asistan, tur: "red", baslik: kart.baslik, detay: neden))
        kartlariKaydet()
        snapshotGuncelle()
    }

    /// Kartı kullanıcı elle düzenledi
    func kartGuncelle(_ kart: Kart) {
        guard let i = kartlar.firstIndex(where: { $0.id == kart.id }) else { return }
        kartlar[i] = kart
        kartlariKaydet()
    }

    /// Soru kartında konuşmayı bitirir; kullanıcının yazdıkları cevap olarak hafızaya geçer.
    func soruyuTamamla(_ kart: Kart) {
        guard let i = kartlar.firstIndex(where: { $0.id == kart.id }) else { return }
        let cevap = kartlar[i].kullaniciMesajlari.joined(separator: " / ")
        guard !cevap.isEmpty else { return }
        kartlar[i].durum = .cevaplandi
        kartlar[i].cevap = cevap
        Memory.cevapKaydet(soru: kart.baslik, cevap: cevap)
        kaydet(Olay(kaynak: .asistan, tur: "cevap", baslik: kart.baslik, detay: cevap))
        kartlariKaydet()
        snapshotGuncelle()
    }

    /// Asistanın önerisi yerine kullanıcının kendi önerisini kaydedip kartı kapatır.
    /// `metin` boşsa kart konuşmasında yazdıkları kullanılır.
    func kendiOnerisiyleKapat(_ kart: Kart, metin: String?) {
        guard let i = kartlar.firstIndex(where: { $0.id == kart.id }) else { return }
        let k = kartlar[i]
        let yazilan = metin?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? k.kullaniciMesajlari.joined(separator: " / ").nilIfEmpty
        guard let oneri = yazilan else { return }
        kartlar[i].durum = .kendiOnerisi
        kartlar[i].cevap = oneri
        Memory.cevapKaydet(soru: "Önerimi kabul etmedi, kendi önerisiyle kapattı: \(k.baslik)", cevap: oneri)
        kaydet(Olay(kaynak: .asistan, tur: "kendi-onerisi", baslik: k.baslik, detay: oneri))
        kartlariKaydet()
        snapshotGuncelle()

        // Kalıcı tercihi tek cümleye damıt ve "öğrendiklerim"e ekle
        let konusma = (k.mesajlar ?? []).map { "\($0.rol == .sen ? "Kullanıcı" : "Asistan"): \($0.metin)" }.joined(separator: "\n")
        let istek = """
        \(Brain.kartBaglami(k))
        \(konusma.isEmpty ? "" : "\nKart üzerine konuşma:\n" + konusma)

        Kullanıcı bu önerini kabul etmedi ve kartı KENDİ önerisiyle kapattı:
        "\(oneri)"

        Bundan kullanıcının çalışma tarzı ya da tercihleri hakkında çıkan kalıcı dersi TEK cümleyle yaz
        (ör. "Test önerilerinde kapsamı dar tutmayı, 3-4 odaklı testi tercih ediyor."). Yalnız cümleyi yaz, başka bir şey yazma.
        Genellenebilir bir ders yoksa yalnız "YOK" yaz.
        """
        let model = ayarlar.dusunmeModeli
        Task {
            guard let s = try? await ClaudeRunner.calistir(istek: istek, sistem: Brain.kisilik, model: model, zamanAsimi: 90)
            else { return }
            let ders = s.metin.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ders.isEmpty, ders.uppercased() != "YOK", ders.count < 400 else { return }
            Memory.ogrenilenEkle([ders])
        }
    }

    /// Öneri/görev kartı üzerine konuşulduysa, kullanıcının söylediklerini öğrenmek için kaydet.
    private func konusmayiHafizayaYaz(_ kart: Kart, sonuc: String) {
        let yazilanlar = kart.kullaniciMesajlari
        guard !yazilanlar.isEmpty, kart.tur != .soru || sonuc != "cevaplandı" else { return }
        Memory.cevapKaydet(soru: "[\(kart.tur.rawValue) · \(sonuc)] \(kart.baslik)", cevap: yazilanlar.joined(separator: " / "))
    }

    /// Kart hakkında asistanla konuş. Her kartın kendi claude oturumu var.
    func kartaYaz(_ kart: Kart, _ metin: String) {
        let temiz = metin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !temiz.isEmpty, let i = kartlar.firstIndex(where: { $0.id == kart.id }),
              !kartBekliyor.contains(kart.id) else { return }
        kartlar[i].mesajlar = (kartlar[i].mesajlar ?? []) + [SohbetMesaji(rol: .sen, metin: temiz)]
        kartlariKaydet()
        kartBekliyor.insert(kart.id)
        let kartId = kart.id
        let eskiOturum = kartlar[i].oturum
        // Oturum yoksa ya da kaybolduysa kartı ve önceki konuşmayı baştan ver
        let tamBaglam: String = {
            let k = kartlar[i]
            let gecmis = (k.mesajlar ?? []).dropLast().map { "\($0.rol == .sen ? "Kullanıcı" : "Sen"): \($0.metin)" }
            return Brain.kartBaglami(k) + (gecmis.isEmpty ? "" : "\n\nŞimdiye kadarki konuşma:\n" + gecmis.joined(separator: "\n"))
                + "\n\nKullanıcı: " + temiz
        }()
        let sistem = Brain.kisilik + "\n\n" + Brain.kartKurallari + "\n" + Brain.gitNotu
        let model = ayarlar.sohbetModeli

        Task { @MainActor in
            defer { kartBekliyor.remove(kartId) }
            var cevap: String
            var yeniOturum = eskiOturum
            do {
                do {
                    guard let o = eskiOturum else { throw ClaudeRunner.Hata.basarisiz("oturum yok") }
                    cevap = try await ClaudeRunner.calistir(
                        istek: temiz, sistem: sistem, model: model, araclar: Brain.sohbetAraclari, izinler: Brain.sohbetIzinleri,
                        oturum: .devam(o), ekDizinler: [Paths.projeler]).metin
                } catch {
                    let id = UUID().uuidString.lowercased()
                    cevap = try await ClaudeRunner.calistir(
                        istek: tamBaglam, sistem: sistem, model: model, araclar: Brain.sohbetAraclari, izinler: Brain.sohbetIzinleri,
                        oturum: .yeni(id), ekDizinler: [Paths.projeler]).metin
                    yeniOturum = id
                }
            } catch {
                cevap = "⚠️ \(error.localizedDescription)"
            }
            guard let j = kartlar.firstIndex(where: { $0.id == kartId }) else { return }
            kartlar[j].oturum = yeniOturum
            let (gorunen, aksiyonlar) = etiketleriIsle(cevap, kartIndex: j)
            kartlar[j].mesajlar = (kartlar[j].mesajlar ?? [])
                + [SohbetMesaji(rol: .asistan, metin: gorunen, aksiyonlar: aksiyonlar.isEmpty ? nil : aksiyonlar)]
            kartlariKaydet()
        }
    }

    // MARK: - Proje bekçisi

    func bekciTara() async {
        guard ayarlar.bekciAktif, !bekciTariyor else { return }
        bekciTariyor = true
        defer { bekciTariyor = false }
        let aktifler = store.aktifProjeler(gun: 7)
        let bulgular = await Task.detached(priority: .utility) { GitBekci.tara(aktifler: aktifler) }.value
        bekciBulgulari = bulgular
        sonBekciTarama = .now

        // Daha önce kartı açılmamış yeni bulgular için kart
        var gorulen = Set(JSONDosya.oku(Paths.bekci, [String].self) ?? [])
        var yeniKartlar: [Kart] = []
        for b in bulgular where !gorulen.contains(b.anahtar) {
            gorulen.insert(b.anahtar)
            yeniKartlar.append(Kart(tur: .oneri, baslik: b.baslik, aciklama: b.aciklama, proje: b.proje, claudeIstek: b.claudeIstek))
        }
        JSONDosya.yaz(Paths.bekci, Array(gorulen))
        guard !yeniKartlar.isEmpty else { return }
        kartlar.append(contentsOf: yeniKartlar)
        kartlariKaydet()
        let acil = bulgular.filter { $0.oncelik == 0 && yeniKartlar.map(\.baslik).contains($0.baslik) }
        if !acil.isEmpty {
            bildir(baslik: "Proje bekçisi: dikkat", govde: acil.map(\.baslik).joined(separator: "\n"), sekme: .kartlar)
        } else {
            bekleyenBildirim.append(contentsOf: yeniKartlar)
        }
        snapshotGuncelle()
    }

    // MARK: - Brifingler

    private func bildir(baslik: String, govde: String, sekme: Sekme) {
        let icerik = UNMutableNotificationContent()
        icerik.title = baslik
        icerik.body = govde
        icerik.userInfo = ["sekme": sekme.rawValue]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: icerik, trigger: nil))
    }

    private func bilgiKartiEkle(_ s: Brifing.Sonuc, proje: String?) {
        // Eski, okunmamış brifingleri kendiliğinden kapat
        for i in kartlar.indices where kartlar[i].tur == .bilgi && kartlar[i].durum == .bekliyor
            && (kartlar[i].proje == proje || Date.now.timeIntervalSince(kartlar[i].olusturma) > 20 * 3600) {
            kartlar[i].durum = .onaylandi
        }
        kartlar.append(Kart(tur: .bilgi, baslik: s.baslik, aciklama: s.metin, proje: proje))
        kartlariKaydet()
        let ilkMaddeler = s.metin.split(separator: "\n").prefix(3)
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "") }
            .joined(separator: "\n")
        bildir(baslik: s.baslik, govde: ilkMaddeler, sekme: .kartlar)
        snapshotGuncelle()
    }

    /// Kullanıcı bir projeye uzun aradan sonra döndüyse "nerede kalmıştın" notu hazırlar.
    func projeDonusKontrol(_ proje: String, zorla: Bool = false) {
        guard !donusBekleyen.contains(proje) else { return }
        var verilenler = ud.dictionary(forKey: "donusBrifingleri") as? [String: Double] ?? [:]
        if !zorla {
            if let son = verilenler[proje], Date.now.timeIntervalSince1970 - son < 12 * 3600 { return }
            let onceki = store.sonAktivite(proje: proje, once: .now.addingTimeInterval(-300))
            if let o = onceki, Date.now.timeIntervalSince(o) < ayarlar.donusEsigiSaat * 3600 { return }
            // Hiç kayıt yoksa ancak git/devlog bilgisi varsa anlamlı bir not çıkar
            if onceki == nil, Brifing.devlogBolumu(proje) == nil,
               !FileManager.default.fileExists(atPath: Paths.projeler.appendingPathComponent(proje).appendingPathComponent(".git").path) {
                return
            }
        }
        let onceki = store.sonAktivite(proje: proje, once: .now.addingTimeInterval(-300))
        let uzaklik = onceki.map { Date.now.timeIntervalSince($0) }
        let olaylar = store.projeOlaylari(proje, turler: ["istek", "yanit", "commit", "odak"], limit: 30)
        verilenler[proje] = Date.now.timeIntervalSince1970
        ud.set(verilenler, forKey: "donusBrifingleri")
        donusBekleyen.insert(proje)
        let model = ayarlar.dusunmeModeli
        Task { @MainActor in
            defer { donusBekleyen.remove(proje) }
            let istek = await Task.detached { Brifing.donusIstemi(proje: proje, uzaklik: uzaklik, olaylar: olaylar) }.value
            do {
                let s = try await Brifing.uret(istek, model: model)
                bilgiKartiEkle(s, proje: proje)
                kaydet(Olay(kaynak: .asistan, tur: "donus-brifingi", proje: proje, baslik: s.baslik))
            } catch {
                sonHata = "Dönüş notu: \(error.localizedDescription)"
            }
        }
    }

    /// Günün ilk etkinliğinde (05:00 sonrası) günaydın brifingi
    private func sabahKontrol() {
        guard ayarlar.sabahBrifingi, !brifingHazirlaniyor,
              Calendar.current.component(.hour, from: .now) >= 5,
              ud.string(forKey: "gunBrifingi") != Tarih.bugun else { return }
        Task { await gunBrifingi() }
    }

    func gunBrifingi() async {
        guard !brifingHazirlaniyor else { return }
        brifingHazirlaniyor = true
        defer { brifingHazirlaniyor = false }
        ud.set(Tarih.bugun, forKey: "gunBrifingi")
        if sonBekciTarama == nil { await bekciTara() }

        // Bugünden önceki en son günlük
        let dosyalar = ((try? FileManager.default.contentsOfDirectory(at: Paths.gunluk, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "md" && $0.deletingPathExtension().lastPathComponent < Tarih.bugun }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        let dun = dosyalar.first.map(Memory.oku) ?? ""
        var sureler: [String: Double] = [:]
        for o in store.olaylar(since: .now.addingTimeInterval(-2 * 86400), limit: 20000) where o.tur == "odak" {
            if let p = o.proje, let s = o.sure { sureler[p, default: 0] += s }
        }
        let projeSureleri = sureler.map { ($0.key, Int($0.value / 60)) }.sorted { $0.1 > $1.1 }
        let istek = Brifing.gunIstemi(
            dunGunlugu: dun, gorevler: gorevler,
            mailOzeti: ayarlar.mailAktif && !mailler.isEmpty ? MailObserver.ozetMetni(mailler) : nil,
            bekci: bekciBulgulari, bekleyenKart: bekleyenKartlar.count, projeSureleri: projeSureleri)
        do {
            let s = try await Brifing.uret(istek, model: ayarlar.dusunmeModeli)
            bilgiKartiEkle(s, proje: nil)
            Memory.gunlugeEkle("**\(s.baslik)**\n\(s.metin)")
            kaydet(Olay(kaynak: .asistan, tur: "gun-brifingi", baslik: s.baslik))
        } catch {
            ud.removeObject(forKey: "gunBrifingi")   // sonra tekrar denesin
            sonHata = "Brifing: \(error.localizedDescription)"
        }
    }

    // MARK: - Aksiyonlar (Claude Code)

    /// Sohbetteki ya da kart konuşmasındaki bir "Aksiyon Al" butonu
    func aksiyonBaslat(_ a: AksiyonOnerisi, mesaj: UUID, kart: UUID? = nil) {
        func isaretle(_ liste: inout [SohbetMesaji]) {
            guard let i = liste.firstIndex(where: { $0.id == mesaj }),
                  let j = liste[i].aksiyonlar?.firstIndex(where: { $0.id == a.id }) else { return }
            liste[i].aksiyonlar?[j].baslatildi = .now
        }
        if let kart, let k = kartlar.firstIndex(where: { $0.id == kart }) {
            var m = kartlar[k].mesajlar ?? []
            isaretle(&m)
            kartlar[k].mesajlar = m
            kartlariKaydet()
        } else {
            isaretle(&sohbet)
            sohbetiKaydet()
        }
        Aksiyon.claudeBaslat(proje: a.proje, istek: a.istek)
        kaydet(Olay(kaynak: .asistan, tur: "aksiyon", proje: a.proje, baslik: String(a.istek.prefix(120)), detay: a.istek))
    }

    /// Kartın içeriğinden ve üzerine yapılan konuşmadan Claude Code isteği taslağı
    func kartAksiyonTaslagi(_ kart: Kart) -> String {
        if let i = kart.claudeIstek { return i }
        var parcalar = [kart.baslik]
        if !kart.aciklama.isEmpty { parcalar.append(kart.aciklama) }
        let yazilanlar = kart.kullaniciMesajlari
        if !yazilanlar.isEmpty { parcalar.append("Benim notlarım: " + yazilanlar.joined(separator: " / ")) }
        return parcalar.joined(separator: "\n\n")
    }

    /// Kart için Claude Code'u başlatır ve kartı kapatır
    func kartAksiyonu(_ kart: Kart, istek: String) {
        let temiz = istek.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !temiz.isEmpty, let i = kartlar.firstIndex(where: { $0.id == kart.id }) else { return }
        kartlar[i].claudeIstek = temiz
        kartlar[i].durum = .onaylandi
        konusmayiHafizayaYaz(kartlar[i], sonuc: "aksiyon alındı")
        Aksiyon.claudeBaslat(proje: kart.proje, istek: temiz)
        kaydet(Olay(kaynak: .asistan, tur: "aksiyon", proje: kart.proje, baslik: kart.baslik, detay: temiz))
        kartlariKaydet()
        snapshotGuncelle()
    }

    // MARK: - Görevler

    func gorevleriKaydet() {
        JSONDosya.yaz(Paths.gorevler, gorevler)
        snapshotGuncelle()
    }

    func gorevEkle(_ g: Gorev) {
        gorevler.append(g)
        gorevleriKaydet()
    }

    func gorevDegistir(_ g: Gorev) {
        guard let i = gorevler.firstIndex(where: { $0.id == g.id }) else { return }
        var yeni = gorevler[i]
        if yeni.tekrar == "gunluk" {
            yeni.tamamTarih = yeni.tamamTarih == Tarih.bugun ? nil : Tarih.bugun
        } else {
            yeni.tamam.toggle()
            yeni.tamamTarih = yeni.tamam ? Tarih.bugun : nil
        }
        gorevler[i] = yeni
        gorevleriKaydet()
    }

    func gorevSil(_ g: Gorev) {
        gorevler.removeAll { $0.id == g.id }
        gorevleriKaydet()
    }

    // MARK: - Sohbet

    struct SohbetKaydi: Codable {
        var oturum: String?
        var mesajlar: [SohbetMesaji]
        var arsivId: UUID?
    }

    private func sohbetiKaydet() {
        JSONDosya.yaz(Paths.sohbet, SohbetKaydi(oturum: sohbetOturum, mesajlar: Array(sohbet.suffix(200)), arsivId: sohbetArsivId))
    }

    /// Mevcut sohbeti arşive kaldırır (özeti arka planda çıkar) ve boş bir sohbet açar.
    func yeniSohbet() {
        guard !sohbetBekliyor else { return }
        mevcutSohbetiArsivle()
        sohbet = []
        sohbetOturum = nil
        sohbetArsivId = nil
        sohbetiKaydet()
    }

    private func mevcutSohbetiArsivle() {
        guard sohbet.contains(where: { $0.rol == .sen }) else { return }
        let ilk = sohbet.first(where: { $0.rol == .sen })?.metin ?? "Sohbet"
        let a = ArsivSohbet(id: sohbetArsivId ?? UUID(),
                            baslik: String(ilk.prefix(50)),
                            ozet: nil,
                            baslangic: sohbet.first?.ts ?? .now,
                            bitis: sohbet.last?.ts ?? .now,
                            oturum: sohbetOturum,
                            mesajlar: sohbet)
        JSONDosya.yaz(a.url, a)
        arsiviYukle()
        ozetle(a)
    }

    private func arsiviYukle() {
        let dosyalar = (try? FileManager.default.contentsOfDirectory(at: Paths.sohbetler, includingPropertiesForKeys: nil)) ?? []
        arsiv = dosyalar.filter { $0.pathExtension == "json" }
            .compactMap { JSONDosya.oku($0, ArsivSohbet.self) }
            .sorted { $0.bitis > $1.bitis }
    }

    private func ozetle(_ a: ArsivSohbet) {
        let istek = Brain.sohbetOzetIstemi(a.mesajlar)
        let model = ayarlar.dusunmeModeli
        Task { @MainActor in
            guard let s = try? await ClaudeRunner.calistir(istek: istek, sistem: Brain.kisilik, model: model,
                                                           sema: Brain.sohbetOzetSemasi, zamanAsimi: 180),
                  let j = s.yapisal,
                  var guncel = JSONDosya.oku(a.url, ArsivSohbet.self) else { return }
            let baslik = (j["baslik"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let ozet = (j["ozet"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !baslik.isEmpty { guncel.baslik = baslik }
            guncel.ozet = ozet.isEmpty ? "(özet yok)" : ozet
            JSONDosya.yaz(a.url, guncel)
            if !ozet.isEmpty { Memory.gunlugeEkle("**Sohbet — \(guncel.baslik):** \(ozet)") }
            Memory.ogrenilenEkle(j["ogrenilenler"] as? [String] ?? [])
            arsiviYukle()
        }
    }

    /// Arşivdeki bir sohbeti yeniden açar; mevcut sohbet varsa önce o arşivlenir.
    func sohbeteDevamEt(_ a: ArsivSohbet) {
        guard !sohbetBekliyor else { return }
        if sohbetArsivId != a.id { mevcutSohbetiArsivle() }
        sohbet = a.mesajlar
        sohbetOturum = a.oturum
        sohbetArsivId = a.id
        try? FileManager.default.removeItem(at: a.url)
        sohbetiKaydet()
        arsiviYukle()
        sekme = .sohbet
    }

    func arsivSil(_ a: ArsivSohbet) {
        try? FileManager.default.removeItem(at: a.url)
        arsiviYukle()
    }

    func gonder(_ metin: String) {
        let temiz = metin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !temiz.isEmpty, !sohbetBekliyor else { return }
        sohbet.append(SohbetMesaji(rol: .sen, metin: temiz))
        sohbetiKaydet()
        kaydet(Olay(kaynak: .asistan, tur: "sohbet", baslik: String(temiz.prefix(120)), detay: temiz))
        sohbetBekliyor = true
        let istek = Brain.sohbetBaglami(simdi: simdiMetni, gorevler: gorevler) + "\n\n" + temiz
        let sistem = Brain.kisilik + "\n\n" + Brain.sohbetKurallari + "\n" + Brain.gitNotu
        let model = ayarlar.sohbetModeli
        let oturum = sohbetOturum

        Task { @MainActor in
            defer { sohbetBekliyor = false }
            do {
                let sonuc: ClaudeRunner.Sonuc
                @MainActor func yeniOturumla() async throws -> ClaudeRunner.Sonuc {
                    let id = UUID().uuidString.lowercased()
                    let s = try await ClaudeRunner.calistir(
                        istek: istek, sistem: sistem, model: model, araclar: Brain.sohbetAraclari, izinler: Brain.sohbetIzinleri,
                        oturum: .yeni(id), ekDizinler: [Paths.projeler])
                    sohbetOturum = id
                    return s
                }
                if let oturum {
                    do {
                        sonuc = try await ClaudeRunner.calistir(
                            istek: istek, sistem: sistem, model: model, araclar: Brain.sohbetAraclari, izinler: Brain.sohbetIzinleri,
                            oturum: .devam(oturum), ekDizinler: [Paths.projeler])
                    } catch {
                        sonuc = try await yeniOturumla()
                    }
                } else {
                    sonuc = try await yeniOturumla()
                }
                let (gorunen, aksiyonlar) = etiketleriIsle(sonuc.metin)
                sohbet.append(SohbetMesaji(rol: .asistan, metin: gorunen, aksiyonlar: aksiyonlar.isEmpty ? nil : aksiyonlar))
            } catch {
                sohbet.append(SohbetMesaji(rol: .asistan, metin: "⚠️ \(error.localizedDescription)"))
            }
            sohbetiKaydet()
        }
    }

    /// Asistan cevabındaki <hatirla>, <gorev>, <oneri> etiketlerini uygular ve metinden çıkarır.
    private func etiketleriIsle(_ metin: String, kartIndex: Int? = nil) -> (String, [AksiyonOnerisi]) {
        var sonuc = metin
        var aksiyonlar: [AksiyonOnerisi] = []
        let desen = #"<(hatirla|gorev|oneri|guncelle|aksiyon)([^>]*)>([\s\S]*?)</\1>"#
        guard let rx = try? NSRegularExpression(pattern: desen) else { return (metin, []) }
        let ns = metin as NSString
        var notlar: [String] = []
        for m in rx.matches(in: metin, range: NSRange(location: 0, length: ns.length)).reversed() {
            let tur = ns.substring(with: m.range(at: 1))
            let attr = Self.nitelikler(ns.substring(with: m.range(at: 2)))
            let icerik = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
            switch tur {
            case "hatirla":
                Memory.ogrenilenEkle([icerik])
                notlar.append("🧠 Hatırladım: \(icerik)")
            case "gorev":
                gorevEkle(Gorev(baslik: icerik, tarih: attr["tarih"], saat: attr["saat"], tekrar: attr["tekrar"], kaynak: "sohbet"))
                notlar.append("✅ Yapılacaklara eklendi: \(icerik)")
            case "oneri":
                kartlar.append(Kart(tur: .oneri, baslik: icerik, proje: attr["proje"], claudeIstek: attr["istek"]))
                kartlariKaydet()
                notlar.append("💡 Öneri kartı oluşturuldu: \(icerik)")
            case "aksiyon":
                if !icerik.isEmpty {
                    let proje = attr["proje"] ?? (kartIndex.flatMap { kartlar.indices.contains($0) ? kartlar[$0].proje : nil })
                    aksiyonlar.insert(AksiyonOnerisi(proje: proje, istek: icerik), at: 0)
                }
            case "guncelle":
                guard let k = kartIndex, kartlar.indices.contains(k) else { break }
                if let v = attr["baslik"] { kartlar[k].baslik = v }
                if let v = attr["istek"] { kartlar[k].claudeIstek = v }
                if let v = attr["proje"] { kartlar[k].proje = v }
                if let v = attr["tarih"] { kartlar[k].gorevTarih = v }
                if let v = attr["saat"] { kartlar[k].gorevSaat = v }
                if !icerik.isEmpty { kartlar[k].aciklama = icerik }
                notlar.append("✏️ Kartı güncelledim.")
            default: break
            }
            sonuc = (sonuc as NSString).replacingCharacters(in: m.range, with: "")
        }
        sonuc = sonuc.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notlar.isEmpty { sonuc += "\n\n" + notlar.reversed().joined(separator: "\n") }
        snapshotGuncelle()
        return (sonuc, aksiyonlar)
    }

    private static func nitelikler(_ s: String) -> [String: String] {
        guard let rx = try? NSRegularExpression(pattern: #"(\w+)="([^"]*)""#) else { return [:] }
        let ns = s as NSString
        var d: [String: String] = [:]
        for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let v = ns.substring(with: m.range(at: 2))
            if !v.isEmpty { d[ns.substring(with: m.range(at: 1))] = v }
        }
        return d
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
