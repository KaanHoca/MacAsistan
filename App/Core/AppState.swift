import AppKit
import Carbon.HIToolbox
import Foundation
import ServiceManagement
import UserNotifications
import WidgetKit

enum Sekme: String, CaseIterable, Identifiable {
    case simdi = "Şimdi", kartlar = "Sorular", sohbet = "Sohbet", terminal = "Terminal", gorevler = "Yapılacaklar", ben = "Ben", gece = "Gece"
    var id: String { rawValue }
    var ikon: String {
        switch self {
        case .simdi: "waveform.path.ecg"
        case .kartlar: "questionmark.bubble"
        case .sohbet: "bubble.left.and.bubble.right"
        case .terminal: "terminal"
        case .gorevler: "checklist"
        case .ben: "person.crop.circle"
        case .gece: "moon.stars"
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
    /// Son 7 günün odak süresi (dakika), eskiden yeniye — Şimdi panelindeki küçük grafik
    @Published private(set) var haftalikOdak: [(Date, Int)] = []
    private var sonHaftaHesabi = Date.distantPast
    private struct BekciSonucu: Codable { var zaman: Date; var bulgular: [GitBekci.Bulgu] }
    private static var bekciSonucDosyasi: URL { Paths.root.appendingPathComponent("bekci-sonuc.json") }
    @Published var ayarlar = Ayarlar()
    @Published private(set) var mailler: [MailObserver.Mail] = []
    @Published private(set) var mailHata: String?
    @Published private(set) var bekciBulgulari: [GitBekci.Bulgu] = []
    @Published private(set) var bekciTariyor = false
    @Published private(set) var sonBekciTarama: Date?
    @Published private(set) var brifingHazirlaniyor = false
    @Published private(set) var kisayolKayitli = false
    @Published private(set) var dikteKisayolKayitli = false
    @Published private(set) var duraklatBitis: Date?
    @Published private(set) var beyinDurumu: WidgetSnapshot.BeyinDurumu = .bilinmiyor
    @Published private(set) var beyinNotu: String?
    @Published private(set) var sonBasariliBeyin: Date?
    @Published private(set) var toparlaniyor = false
    @Published private(set) var sonToparlama: Date?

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
    private var ardisikBeyinHatasi = 0
    private var beyinYoklaniyor = false
    private var bekleyenWidgetYenileme: DispatchWorkItem?
    private let baslangic = Date.now
    /// Geçmişten devam ettirilen sohbetin arşiv kimliği (tekrar kapanınca aynı kaydın üzerine yazılır)
    private var sohbetArsivId: UUID?
    private let ud = UserDefaults.standard

    var bekleyenKartlar: [Kart] { kartlar.filter { $0.durum == .bekliyor && !$0.ertelendi } }
    var ertelenenKartlar: [Kart] { kartlar.filter { $0.durum == .bekliyor && $0.ertelendi } }
    var duraklatildi: Bool { (duraklatBitis ?? .distantPast) > .now }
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
        if let b = JSONDosya.oku(Self.bekciSonucDosyasi, BekciSonucu.self) {
            bekciBulgulari = b.bulgular
            sonBekciTarama = b.zaman
        }
        // Önceki açılışta özetlenemeden kalanları özetle
        // Tek tek ve açılış başına en fazla 5 (her biri ayrı bir claude süreci)
        let ozetsizler = Array(arsiv.filter { $0.ozet == nil }.prefix(5))
        if !ozetsizler.isEmpty { Task { for a in ozetsizler { await ozetleCalistir(a) } } }
        sonDusunme = ud.object(forKey: "sonDusunme") as? Date
        duraklatBitis = (ud.object(forKey: "duraklatBitis") as? Date).flatMap { $0 > .now ? $0 : nil }
        sonBasariliBeyin = ud.object(forKey: "sonBasariliBeyin") as? Date
        sonToparlama = ud.object(forKey: "sonToparlama") as? Date
        ClaudeRunner.izleyici = { basarili, hata in
            Task { @MainActor in AppState.shared.beyinSonucu(basarili: basarili, hata: hata) }
        }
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
            TerminalYonetici.shared.hookGuncelle(self.claudeObs.oturumlar)
            self.snapshotGuncelle()
        }
        TerminalYonetici.shared.onHaber = { [weak self] o, yanit in self?.terminalHaberi(o, yanit: yanit) }
        TerminalYonetici.shared.onSoru = { [weak self] o, s in self?.terminalSorusuGeldi(o, s) }
        TerminalYonetici.shared.onKayip = { [weak self] n in
            guard let self else { return }
            self.sohbet.append(SohbetMesaji(rol: .asistan, metin: "🔌 **\(n) terminal kapanmış** (Mac yeniden başlamış ya da tmux kapanmış). Terminal sekmesindeki \"Yeniden başlatmada kapananlar\" listesinden Claude Code konuşmalarını kaldıkları yerden sürdürebilirsin."))
            self.sohbetiKaydet()
        }
        claudeObs.onBildirim = { sid, tur, mesaj in TerminalYonetici.shared.bildirimGeldi(oturum: sid, tur: tur, mesaj: mesaj) }
        mailObs.onOlay = { [weak self] o in Task { @MainActor in self?.kaydet(o) } }
        mailObs.onDurum = { [weak self] m, h in
            Task { @MainActor in
                self?.mailler = m
                self?.mailHata = h
            }
        }
        mailObs.aktif = { [weak self] in
            // Zamanlayıcıdan ana thread'de çağrılır
            MainActor.assumeIsolated { (self?.ayarlar.mailAktif ?? false) && !(self?.duraklatildi ?? true) }
        }
        appObs.aktif = { [weak self] in
            MainActor.assumeIsolated { !(self?.duraklatildi ?? false) }
        }
        appObs.baslat()
        projObs.baslat()
        claudeObs.baslat()
        mailObs.baslat()

        GlobalKisayol.shared.kaydet(id: 1, tus: kVK_Space, degistirici: optionKey) { HizliPanel.degistir() }
        GlobalKisayol.shared.kaydet(id: 2, tus: kVK_Space, degistirici: controlKey | optionKey) { HizliPanel.goster(dikte: true) }
        kisayolKayitli = GlobalKisayol.shared.kayitli
        dikteKisayolKayitli = GlobalKisayol.shared.dikteKayitli

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        // İzin bildirimlerinde uygulamayı açmadan cevap verilebilsin
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: "terminal-izin", actions: [
                UNNotificationAction(identifier: "izin-evet", title: "Evet, izin ver"),
                UNNotificationAction(identifier: "izin-hayir", title: "Hayır", options: [.destructive]),
            ], intentIdentifiers: []),
        ])

        timerlar = [
            Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.dusunmeKontrol()
                    self?.toparlamaKontrol()
                }
            },
            Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if let b = self.duraklatBitis, b <= .now { self.devamEt() }
                    self.gorevHatirlat()
                    self.erisimIzni = AppObserver.erisimIzniVarMi(sor: false)
                    self.beyinYoklamaKontrol()
                    self.snapshotGuncelle()
                }
            },
            // Widget butonlarından gelen komutlar
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.widgetKomutlariniIsle() }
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
        if duraklatildi, [.uygulama, .proje, .claude, .mail].contains(o.kaynak) { return }
        store.ekle(o)
        if o.tur != "baslatildi" { yeniOlay += 1 }
    }

    var simdiMetni: String {
        if duraklatildi { return "Duraklatıldı" }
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
        // Yalnız değiştiyse yayınla: her yayın paneli baştan çizdiriyor
        let yeni = store.bugunProjeSureleri()
        if yeni.map(\.0) != bugunProjeler.map(\.0) || yeni.map(\.1) != bugunProjeler.map(\.1) { bugunProjeler = yeni }
        if Date.now.timeIntervalSince(sonHaftaHesabi) > 60 || zorla {
            sonHaftaHesabi = .now
            let h = store.gunlukOdak(gun: 7)
            if h.map(\.1) != haftalikOdak.map(\.1) || h.first?.0 != haftalikOdak.first?.0 { haftalikOdak = h }
        }
        var s = WidgetSnapshot()
        s.simdi = simdiMetni
        s.simdiBaslangic = duraklatildi || simdi?.bosta == true ? nil : simdi?.basladi
        let calisan = claudeOturumlari.filter(\.calisiyor)
        s.claudeOturum = calisan.count
        if let o = claudeOturumlari.first, let istek = o.sonIstek {
            let ilkSatir = istek.split(whereSeparator: \.isNewline).first.map(String.init) ?? istek
            s.sonIstek = "\(o.proje ?? "?"): \(ilkSatir.prefix(80))"
        }
        s.asistanNotu = durumNotu
        s.bekleyen = bekleyenKartlar.count
        if let k = bekleyenKartlar.last {
            s.ustKart = .init(id: k.id.uuidString, tur: k.tur.rawValue, baslik: k.baslik, proje: k.proje)
        }
        s.gorevler = acikGorevler
            .sorted { ($0.saat ?? "99") < ($1.saat ?? "99") }
            .prefix(8)
            .map { .init(id: $0.id.uuidString, baslik: $0.baslik, saat: $0.saat) }
        s.duraklatildi = duraklatildi ? duraklatBitis : nil
        s.beyin = beyinDurumu
        s.beyinNotu = beyinNotu
        s.bekciAcil = bekciBulgulari.filter { $0.oncelik == 0 }.count
        s.bugunProjeler = bugunProjeler.prefix(5).map { .init(ad: $0.0, dakika: $0.1) }

        var karsilastir = s; karsilastir.guncellendi = sonSnapshot?.guncellendi ?? s.guncellendi
        guard zorla || karsilastir != sonSnapshot else { return }
        sonSnapshot = s
        SharedStore.save(s)
        // Sık yenilemeyi sınırla ama son değişikliği kaçırma
        bekleyenWidgetYenileme?.cancel()
        let gecen = Date.now.timeIntervalSince(sonWidgetYenileme)
        let yenile = DispatchWorkItem { [weak self] in
            self?.sonWidgetYenileme = .now
            WidgetCenter.shared.reloadTimelines(ofKind: SharedStore.widgetKind)
        }
        bekleyenWidgetYenileme = yenile
        DispatchQueue.main.asyncAfter(deadline: .now() + (zorla || gecen > 20 ? 0 : 20 - gecen), execute: yenile)
    }

    // MARK: - Düşünme

    private func dusunmeKontrol() {
        guard !dusunuyor, !duraklatildi else { return }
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
        Bildirim.gonder(icerik)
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
            // Telefon saatli işleri kendi yerel bildirimi olarak kurar; ikinci kez push etme
            Bildirim.gonder(icerik, id: g.id.uuidString, telefona: false)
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
        konusmayiHafizayaYaz(kart, sonuc: kart.claudeIstek != nil && kart.tur == .oneri
                             ? "onaylandı — Claude Code'da başlatıldı, sonucu doğrulanmadı" : "onaylandı")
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
            return Brain.kartBaglami(k)
                + "\n[MacAsistan Terminal sekmesindeki oturumlar:\n\(TerminalYonetici.shared.baglamMetni)]"
                + (gecmis.isEmpty ? "" : "\n\nŞimdiye kadarki konuşma:\n" + gecmis.joined(separator: "\n"))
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
        guard ayarlar.bekciAktif, !bekciTariyor, !duraklatildi else { return }
        bekciTariyor = true
        defer { bekciTariyor = false }
        let aktifler = store.aktifProjeler(gun: 7)
        let bulgular = await Task.detached(priority: .utility) { GitBekci.tara(aktifler: aktifler) }.value
        bekciBulgulari = bulgular
        sonBekciTarama = .now
        // Panel yeniden açılışta "0 bulgu" göstermesin diye son tarama saklanır
        JSONDosya.yaz(Self.bekciSonucDosyasi, BekciSonucu(zaman: .now, bulgular: bulgular))

        // Sorunu giderilmiş bekçi kartlarını kendiliğinden kapat
        let simdikiImzalar = Set(bulgular.compactMap { Self.bekciImzasi($0.baslik) })
        var kapanan = 0
        for i in kartlar.indices where kartlar[i].durum == .bekliyor {
            guard let imza = Self.bekciImzasi(kartlar[i].baslik), !simdikiImzalar.contains(imza) else { continue }
            kartlar[i].durum = .yapildi
            kartlar[i].cevap = "Sorun giderildi (bekçi doğruladı)"
            kapanan += 1
        }
        if kapanan > 0 { kartlariKaydet(); snapshotGuncelle() }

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

    /// Bekçi kart başlığından "proje|tür" imzası (sayılar değişse de aynı kalır)
    static func bekciImzasi(_ baslik: String) -> String? {
        guard let iki = baslik.range(of: ": ") else { return nil }
        let proje = String(baslik[..<iki.lowerBound])
        let geri = baslik[iki.upperBound...]
        let turler: [(String, String)] = [
            ("git deposu yok", "gitYok"), ("uzak depo yok", "uzakYok"), ("push edilmemiş", "pushsuz"),
            ("commit edilmemiş", "commitsiz"), ("gizli anahtar/ortam dosyası git'te", "sirIzleniyor"),
            ("gizli dosya .gitignore'da değil", "sirKorumasiz"),
        ]
        guard let t = turler.first(where: { geri.hasSuffix($0.0) || geri == $0.0 }) else { return nil }
        return "\(proje)|\(t.1)"
    }

    // MARK: - Brifingler

    private func bildir(baslik: String, govde: String, sekme: Sekme) {
        let icerik = UNMutableNotificationContent()
        icerik.title = baslik
        icerik.body = govde
        icerik.userInfo = ["sekme": sekme.rawValue]
        Bildirim.gonder(icerik)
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
        guard !donusBekleyen.contains(proje), zorla || !duraklatildi else { return }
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
        guard ayarlar.sabahBrifingi, !brifingHazirlaniyor, !duraklatildi,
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

    // MARK: - Duraklatma

    /// `dakika` nil ise yarın sabah 08:00'e kadar
    func duraklat(dakika: Int?) {
        let bitis: Date
        if let dakika {
            bitis = .now.addingTimeInterval(Double(dakika) * 60)
        } else {
            let yarin = Calendar.current.date(byAdding: .day, value: 1, to: .now)!
            bitis = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: yarin)!
        }
        duraklatBitis = bitis
        ud.set(bitis, forKey: "duraklatBitis")
        store.ekle(Olay(kaynak: .sistem, tur: "duraklatildi", baslik: "Gözlem \(Tarih.saat.string(from: bitis)) saatine kadar duraklatıldı"))
        simdi = nil
        snapshotGuncelle(zorla: true)
    }

    func devamEt() {
        duraklatBitis = nil
        ud.removeObject(forKey: "duraklatBitis")
        store.ekle(Olay(kaynak: .sistem, tur: "devam", baslik: "Gözlem sürüyor"))
        snapshotGuncelle(zorla: true)
    }

    // MARK: - Ertele / Yaptım

    /// `sure` nil ise yarın sabah 09:00'a ertelenir
    func ertele(_ kart: Kart, sure: TimeInterval?) {
        guard let i = kartlar.firstIndex(where: { $0.id == kart.id }) else { return }
        if let sure {
            kartlar[i].erteleBitis = .now.addingTimeInterval(sure)
        } else {
            let yarin = Calendar.current.date(byAdding: .day, value: 1, to: .now)!
            kartlar[i].erteleBitis = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: yarin)
        }
        kaydet(Olay(kaynak: .asistan, tur: "ertele", baslik: kart.baslik))
        kartlariKaydet()
        snapshotGuncelle(zorla: true)
    }

    func ertelemeyiKaldir(_ kart: Kart) {
        guard let i = kartlar.firstIndex(where: { $0.id == kart.id }) else { return }
        kartlar[i].erteleBitis = nil
        kartlariKaydet()
        snapshotGuncelle(zorla: true)
    }

    /// Kullanıcı kartın konusunu kendisi halletti
    func yaptim(_ kart: Kart) {
        guard let i = kartlar.firstIndex(where: { $0.id == kart.id }) else { return }
        kartlar[i].durum = .yapildi
        konusmayiHafizayaYaz(kartlar[i], sonuc: "kendisi yaptı")
        kaydet(Olay(kaynak: .asistan, tur: "yaptim", proje: kart.proje, baslik: kart.baslik))
        kartlariKaydet()
        snapshotGuncelle(zorla: true)
    }

    // MARK: - Widget komutları

    private func widgetKomutlariniIsle() {
        let komutlar = SharedStore.komutlariAl()
        guard !komutlar.isEmpty else { return }
        for k in komutlar {
            switch k.tur {
            case .gorevDegistir:
                if let g = gorevler.first(where: { $0.id.uuidString == k.id }) { gorevDegistir(g) }
            case .kartYaptim:
                if let kart = kartlar.first(where: { $0.id.uuidString == k.id }) { yaptim(kart) }
            case .kartErtele:
                if let kart = kartlar.first(where: { $0.id.uuidString == k.id }) { ertele(kart, sure: nil) }
            case .duraklat:
                duraklat(dakika: k.dakika)
            case .devam:
                devamEt()
            }
        }
        snapshotGuncelle(zorla: true)
    }

    // MARK: - Beyin sağlığı

    fileprivate func beyinSonucu(basarili: Bool, hata: String?) {
        let onceki = beyinDurumu
        if basarili {
            ardisikBeyinHatasi = 0
            beyinDurumu = .iyi
            beyinNotu = nil
            sonBasariliBeyin = .now
            ud.set(sonBasariliBeyin, forKey: "sonBasariliBeyin")
        } else {
            ardisikBeyinHatasi += 1
            beyinDurumu = ardisikBeyinHatasi >= 2 ? .hata : .uyari
            beyinNotu = "Beyin: " + String((hata ?? "bilinmeyen hata").prefix(60))
            if beyinDurumu == .hata && onceki != .hata {
                bildir(baslik: "MacAsistan'ın beyni çalışmıyor",
                       govde: "claude -p çağrıları başarısız oluyor: \(hata ?? "?"). Ayarlar'dan test edebilirsin.",
                       sekme: .ben)
            }
        }
        if onceki != beyinDurumu { snapshotGuncelle(zorla: true) }
    }

    /// Uzun süredir başarılı çağrı yoksa küçük bir yoklama yapar
    private func beyinYoklamaKontrol() {
        guard !beyinYoklaniyor, Date.now.timeIntervalSince(baslangic) > 120 else { return }
        let son = sonBasariliBeyin ?? .distantPast
        guard Date.now.timeIntervalSince(son) > 6 * 3600 || beyinDurumu == .bilinmiyor else { return }
        Task { await beyniTestEt() }
    }

    func beyniTestEt() async {
        guard !beyinYoklaniyor else { return }
        beyinYoklaniyor = true
        defer { beyinYoklaniyor = false }
        _ = try? await ClaudeRunner.calistir(istek: "Yalnızca 'tamam' yaz.", model: "haiku", zamanAsimi: 90)
    }

    // MARK: - Hafıza toparlama (günlük)

    private func toparlamaKontrol() {
        guard !toparlaniyor, !duraklatildi else { return }
        if let s = sonToparlama, Calendar.current.isDateInToday(s) { return }
        let saat = Calendar.current.component(.hour, from: .now)
        // Akşam ya da kullanıcı bilgisayardan uzaklaştığında (gündüz 10'dan sonra)
        guard saat >= 19 || (saat >= 10 && simdi?.bosta == true) else { return }
        guard Memory.oku(Paths.ogrenilenler).count > 400 else { return }
        // Başarısız denemeden sonra 2 saat bekle
        if let d = ud.object(forKey: "sonToparlamaDenemesi") as? Date, Date.now.timeIntervalSince(d) < 2 * 3600 { return }
        ud.set(Date.now, forKey: "sonToparlamaDenemesi")
        Task { await hafizayiToparla() }
    }

    func hafizayiToparla() async {
        guard !toparlaniyor else { return }
        toparlaniyor = true
        defer { toparlaniyor = false }
        let eski = Memory.oku(Paths.ogrenilenler)
        do {
            let s = try await ClaudeRunner.calistir(istek: Brain.toparlamaIstemi(), sistem: Brain.kisilik,
                                                     model: ayarlar.sohbetModeli, sema: Brain.toparlamaSemasi, zamanAsimi: 300)
            guard let j = s.yapisal, let profil = (j["profil"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !profil.isEmpty else { throw ClaudeRunner.Hata.basarisiz("toparlama çıktısı boş") }
            // Güvenlik: yeni profil eskisinin çok küçük bir kısmıysa bilgi kaybı olabilir, yazma
            if eski.count > 1500 && profil.count < eski.count / 4 {
                throw ClaudeRunner.Hata.basarisiz("yeni profil çok kısa (\(profil.count) / \(eski.count) karakter), uygulanmadı")
            }
            let yedek = Paths.hafizaYedek.appendingPathComponent("ogrenilenler-\(Tarih.bugun)-\(Tarih.saat.string(from: .now).replacingOccurrences(of: ":", with: "")).md")
            Memory.yaz(yedek, eski)
            Memory.yaz(Paths.ogrenilenler, """
            # Öğrendiklerim
            Asistanın gözlemlerden ve sohbetlerden çıkardığı profil. Her gün toparlanır; istediğin satırı silebilir ya da düzeltebilirsin.
            Son toparlama: \(Tarih.uzun.string(from: .now))

            \(profil)

            """)
            let degisiklikler = j["degisiklikler"] as? [String] ?? []
            Memory.yaz(Paths.toparlamaRaporu, """
            # Son hafıza toparlama — \(Tarih.uzun.string(from: .now))
            \(eski.count) → \(profil.count) karakter · yedek: hafiza/yedek/\(yedek.lastPathComponent)

            \(degisiklikler.map { "- \($0)" }.joined(separator: "\n"))
            """)
            sonToparlama = .now
            ud.set(sonToparlama, forKey: "sonToparlama")
            store.ekle(Olay(kaynak: .asistan, tur: "toparlama", baslik: "\(degisiklikler.count) değişiklik"))
        } catch {
            sonHata = "Hafıza toparlama: \(error.localizedDescription)"
        }
    }

    // MARK: - Aksiyonlar (Claude Code)

    /// Sohbetteki ya da kart konuşmasındaki bir "Aksiyon Al" butonu
    func aksiyonBaslat(_ a: AksiyonOnerisi, mesaj: UUID, kart: UUID? = nil) {
        let sonuc = Aksiyon.yurut(a)
        func isaretle(_ liste: inout [SohbetMesaji]) {
            guard let i = liste.firstIndex(where: { $0.id == mesaj }),
                  let j = liste[i].aksiyonlar?.firstIndex(where: { $0.id == a.id }) else { return }
            liste[i].aksiyonlar?[j].baslatildi = .now
            liste[i].aksiyonlar?[j].sonuc = sonuc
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
        kaydet(Olay(kaynak: .asistan, tur: a.kabuk == true ? "komut" : "aksiyon", proje: a.proje,
                    baslik: String(a.istek.prefix(120)), detay: a.istek))
    }

    /// Terminaldeki Claude Code soru soruyor / izin istiyor: sohbete cevap butonlarıyla yaz, bakmıyorsan bildir
    private func terminalSorusuGeldi(_ o: TerminalOturumu, _ s: TerminalSorusu) {
        // Zaten o terminale bakıyorsan cevabı orada verirsin
        guard !TerminalYonetici.shared.bakiliyor(o) else { return }
        let baslik = s.izin ? "Claude Code izin istiyor · \(o.ad)" : "Claude Code soruyor · \(o.ad)"
        sohbet.append(SohbetMesaji(rol: .asistan, metin: "\(s.izin ? "🔐" : "❓") **\(baslik)**", terminalSorusu: s))
        sohbetiKaydet()

        let icerik = UNMutableNotificationContent()
        icerik.title = baslik
        let ayrinti = s.ayrinti.split(separator: "\n").suffix(2).joined(separator: " · ")
        icerik.body = [ayrinti, s.soru].filter { !$0.isEmpty }.joined(separator: "\n")
        icerik.sound = .default
        icerik.userInfo = ["terminal": o.id, "terminalSorusu": s.id.uuidString]
        // Evet/Hayır eylemleri yalnız klasik izin menüsünde (1. seçenek "Yes") anlamlı
        if s.izin, s.secenekler.first?.metin.lowercased().hasPrefix("yes") == true {
            icerik.categoryIdentifier = "terminal-izin"
        }
        Bildirim.gonder(icerik, id: s.id.uuidString)
    }

    /// Sohbetteki ya da bildirimdeki cevap. `secim` nil = reddet (Esc).
    func terminalSorusunuCevapla(_ soruId: UUID, secim: TerminalSorusu.Secenek?) {
        guard let i = sohbet.lastIndex(where: { $0.terminalSorusu?.id == soruId }),
              let s = sohbet[i].terminalSorusu, s.cevap == nil else { return }
        let tamam = TerminalYonetici.shared.cevapla(s, secim: secim)
        sohbet[i].terminalSorusu?.cevap = tamam ? (secim?.metin ?? "Reddedildi") : "geçersiz"
        sohbetiKaydet()
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [soruId.uuidString])
        kaydet(Olay(kaynak: .asistan, tur: "izin-cevabi", proje: s.proje,
                    baslik: "\(s.soru) → \(tamam ? (secim?.metin ?? "Reddedildi") : "geçersiz (ekranda soru yoktu)")",
                    detay: s.ayrinti))
    }

    /// Önceki çalışmada MacAsistan çöktüyse sohbete kısa not
    func cokmeBildir(_ ozetler: [String]) {
        guard !ozetler.isEmpty else { return }
        let metin = "⚠️ **MacAsistan önceki çalışmasında çöktü.**\n" + ozetler.joined(separator: "\n\n")
            + "\n\nAyrıntılar \(CokmeBekcisi.klasor.path.replacingOccurrences(of: Paths.home.path, with: "~")) klasöründe."
        sohbet.append(SohbetMesaji(rol: .asistan, metin: metin))
        sohbetiKaydet()
    }

    /// Uygulama içi terminaldeki Claude Code cevap verdi ya da kapandı: sohbete yaz, bakmıyorsan bildir
    private func terminalHaberi(_ o: TerminalOturumu, yanit: String) {
        let yer = o.proje ?? "Projeler"
        let kapandi = o.bitti
        let baslik = kapandi ? "Claude Code kapandı · \(yer)" : "Claude Code cevap verdi · \(yer)"
        let ozet = yanit.trimmingCharacters(in: .whitespacesAndNewlines)
        var metin = "🖥️ **\(baslik)**\nİstek: \(o.istek.prefix(200))"
        if !ozet.isEmpty { metin += "\n\n\(ozet.prefix(1500))" }
        sohbet.append(SohbetMesaji(rol: .asistan, metin: metin))
        sohbetiKaydet()
        if !TerminalYonetici.shared.bakiliyor(o) {
            let icerik = UNMutableNotificationContent()
            icerik.title = baslik
            icerik.body = ozet.isEmpty ? String(o.istek.prefix(150)) : String(ozet.prefix(200))
            icerik.userInfo = ["terminal": o.id]
            Bildirim.gonder(icerik)
        }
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
        konusmayiHafizayaYaz(kartlar[i], sonuc: "aksiyon Claude Code'da başlatıldı, sonucu doğrulanmadı")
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
        Task { await ozetleCalistir(a) }
    }

    private func ozetleCalistir(_ a: ArsivSohbet) async {
        let istek = Brain.sohbetOzetIstemi(a.mesajlar)
        let model = ayarlar.dusunmeModeli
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
        let istek = Brain.sohbetBaglami(simdi: simdiMetni, gorevler: gorevler, terminaller: TerminalYonetici.shared.baglamMetni) + "\n\n" + temiz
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

    /// Asistan cevabındaki <hatirla>, <gorev>, <oneri>, <aksiyon>, <terminal_kapat>, <gece> etiketlerini uygular ve metinden çıkarır.
    private func etiketleriIsle(_ metin: String, kartIndex: Int? = nil) -> (String, [AksiyonOnerisi]) {
        var sonuc = metin
        var aksiyonlar: [AksiyonOnerisi] = []
        let desen = #"<(hatirla|gorev|oneri|guncelle|aksiyon|komut|terminal_kapat|gece)([^>]*)>([\s\S]*?)</\1>"#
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
            case "aksiyon", "komut":
                if !icerik.isEmpty {
                    let proje = attr["proje"] ?? (kartIndex.flatMap { kartlar.indices.contains($0) ? kartlar[$0].proje : nil })
                    aksiyonlar.insert(AksiyonOnerisi(proje: proje, istek: icerik, oturum: attr["oturum"],
                                                     kabuk: tur == "komut" ? true : nil), at: 0)
                }
            case "gece":
                guard !icerik.isEmpty else { break }
                let baslik = attr["baslik"] ?? String(icerik.prefix(60))
                GeceAjani.shared.oneriEkle(proje: attr["proje"], baslik: baslik, metin: icerik)
                notlar.append("🌙 Gece Ajanı'na öneri olarak eklendi: \(baslik) (Gece sayfasından işleme alabilir ya da kaldırabilirsin)")
            case "terminal_kapat":
                let not = TerminalYonetici.shared.asistanKapat(attr["oturum"] ?? icerik)
                if !not.isEmpty { notlar.append(not) }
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
