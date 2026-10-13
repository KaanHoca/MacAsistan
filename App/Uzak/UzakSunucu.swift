import Foundation
import Network
import Combine

/// iPhone'un bağlandığı WebSocket sunucusu. Yalnız Tailscale (100.64.0.0/10, fd7a:115c:a1e0::/48) ve
/// yerel makineden bağlantı kabul eder; ilk mesaj eşlemedeki gizli anahtarı taşımazsa bağlantıyı kapatır.
@MainActor
final class UzakSunucu {
    static let shared = UzakSunucu()

    private final class Istemci {
        let baglanti: NWConnection
        var dogrulandi = false
        var cihaz = "iPhone"
        /// Bu telefonun canlı izlediği terminaller
        var canlilar: [String: CanliYayin] = [:]
        init(_ b: NWConnection) { baglanti = b }
    }

    private var dinleyici: NWListener?
    private var istemciler: [ObjectIdentifier: Istemci] = [:]
    private var izleme: Set<AnyCancellable> = []
    private var sonGonderilen: Data?
    private var hataliDenemeler: [Date] = []
    /// Telefon cevap alamayınca aynı istekId ile yeniden gönderir; ikinci kez yürütme, ilk cevabı yinele
    private var islenenler: [String] = []
    private var cevaplar: [String: Data] = [:]

    var calisiyor: Bool { dinleyici != nil }

    func baslat() {
        guard dinleyici == nil, let kayit = Telefon.shared.kayit else { return }
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 1 << 20
        let param = NWParameters.tcp
        param.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        param.allowLocalEndpointReuse = true
        // Çift yığınlı (IPv6 joker) dinleyici Tailscale'in utun arayüzünden gelen IPv4 bağlantılarında
        // el sıkışmayı tamamlamıyor (bağlantı "preparing"de kalıyor); IPv4'e sabitle
        (param.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        guard let port = NWEndpoint.Port(rawValue: UInt16(kayit.port)),
              let d = try? NWListener(using: param, on: port) else { return }
        d.newConnectionHandler = { [weak self] b in
            MainActor.assumeIsolated { self?.yeniBaglanti(b) }
        }
        d.stateUpdateHandler = { [weak self] durum in
            if case .failed = durum { MainActor.assumeIsolated { self?.durdur() } }
        }
        d.start(queue: .main)
        dinleyici = d

        // Durum değişince bağlı telefonlara gönder (sık değişir: biriktir, aynıysa gönderme)
        AppState.shared.objectWillChange.merge(with: TerminalYonetici.shared.objectWillChange,
                                               GeceAjani.shared.objectWillChange)
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.yayinla() }
            .store(in: &izleme)
    }

    func durdur() {
        dinleyici?.cancel()
        dinleyici = nil
        for i in istemciler.values { i.baglanti.cancel() }
        istemciler = [:]
        izleme = []
        Telefon.shared.bagliCihazlar = []
    }

    // MARK: Bağlantılar

    private func yeniBaglanti(_ b: NWConnection) {
        guard Self.izinliAdres(b.endpoint) else { b.cancel(); return }
        let i = Istemci(b)
        istemciler[ObjectIdentifier(i)] = i
        b.stateUpdateHandler = { [weak self, weak i] durum in
            switch durum {
            case .failed, .cancelled:
                MainActor.assumeIsolated { if let i { self?.kapat(i) } }
            default: break
            }
        }
        b.start(queue: .main)
        dinle(i)
        // Doğrulanmadan bekleyen bağlantıyı açık tutma
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak i] in
            if let i, !i.dogrulandi { self?.kapat(i) }
        }
    }

    private func kapat(_ i: Istemci) {
        for c in i.canlilar.values { c.bitir() }
        i.canlilar = [:]
        i.baglanti.cancel()
        istemciler[ObjectIdentifier(i)] = nil
        Telefon.shared.bagliCihazlar = istemciler.values.filter(\.dogrulandi).map(\.cihaz)
    }

    private func dinle(_ i: Istemci) {
        i.baglanti.receiveMessage { [weak self, weak i] veri, baglam, _, hata in
            MainActor.assumeIsolated {
                guard let self, let i else { return }
                let tur = (baglam?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                           as? NWProtocolWebSocket.Metadata)?.opcode
                // Yalnız veri çerçeveleri: telefonun 20 sn'lik ping'i (ve pong/close) mesaj sanılıp
                // "Mesaj çözülemedi" hatası doğuruyordu
                if let veri, !veri.isEmpty {
                    switch tur {
                    case .binary: self.canliGirdi(veri, i)
                    case .text: self.isle(veri, i)
                    default: break
                    }
                }
                if hata == nil, self.istemciler[ObjectIdentifier(i)] != nil { self.dinle(i) } else { self.kapat(i) }
            }
        }
    }

    private func gonder(_ y: UzakYanit, _ i: Istemci) {
        guard let veri = try? JSONEncoder().encode(y) else { return }
        // İsteğin cevabını sakla: telefon kaçırıp yeniden sorarsa aynısı gider (veri cevapları büyük olabilir, saklama)
        if let id = y.istekId, y.tip == .tamam || y.tip == .hata { cevaplar[id] = veri }
        gonder(veri, i)
    }

    private func gonder(_ veri: Data, _ i: Istemci, ikili: Bool = false) {
        let meta = NWProtocolWebSocket.Metadata(opcode: ikili ? .binary : .text)
        let baglam = NWConnection.ContentContext(identifier: "mesaj", metadata: [meta])
        i.baglanti.send(content: veri, contentContext: baglam, isComplete: true, completion: .contentProcessed { _ in })
    }

    // MARK: Mesajlar

    private func isle(_ veri: Data, _ i: Istemci) {
        guard let istek = try? JSONDecoder().decode(UzakIstek.self, from: veri) else {
            gonder(UzakYanit(tip: .hata, mesaj: "Mesaj çözülemedi"), i); return
        }
        guard i.dogrulandi else {
            dogrula(istek, i); return
        }
        let id = istek.istekId
        func tamam() { gonder(UzakYanit(tip: .tamam, istekId: id), i) }
        if let id, istek.tip != .merhaba {
            if islenenler.contains(id) {
                if let c = cevaplar[id] { gonder(c, i) } else { tamam() }
                return
            }
            islenenler.append(id)
            if islenenler.count > 500 {
                for eski in islenenler.prefix(100) { cevaplar[eski] = nil }
                islenenler.removeFirst(100)
            }
        }
        func hata(_ m: String) { gonder(UzakYanit(tip: .hata, istekId: id, mesaj: m), i) }
        func veriGonder(metin: String? = nil, metin2: String? = nil, liste: [String]? = nil, mesajlar: [SohbetMesaji]? = nil) {
            gonder(UzakYanit(tip: .veri, istekId: id, metin: metin, metin2: metin2, liste: liste, mesajlar: mesajlar), i)
        }
        let s = AppState.shared
        let t = TerminalYonetici.shared
        let kart = istek.kartId.flatMap { k in s.kartlar.first { $0.id == k } }
        let terminal = istek.terminalId.flatMap { k in t.oturumlar.first { $0.id == k } }

        switch istek.tip {
        case .merhaba:
            gonder(UzakYanit(tip: .durum, istekId: id, durum: durum()), i)
        case .apnsKaydet where istek.laBaslatToken != nil || istek.laToken != nil:
            Telefon.shared.canliKartKaydet(ad: istek.cihaz ?? i.cihaz, baslat: istek.laBaslatToken, guncelle: istek.laToken)
            tamam()
        case .apnsKaydet:
            guard let tk = istek.apnsToken, !tk.isEmpty else { return hata("Token yok") }
            Telefon.shared.cihazKaydet(ad: istek.cihaz ?? i.cihaz, apnsToken: tk, ortam: istek.apnsOrtam ?? "development")
            tamam()

        // Sohbet
        case .sohbetGonder:
            guard let m = istek.metin?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty else { return hata("Boş mesaj") }
            guard !s.sohbetBekliyor else { return hata("Asistan önceki mesaja cevap yazıyor, biraz sonra tekrar dene.") }
            s.gonder(m); tamam()
        case .yeniSohbet:
            guard !s.sohbetBekliyor else { return hata("Asistan cevap yazarken yeni sohbet açılamaz.") }
            s.yeniSohbet(); tamam()
        case .arsivDetay:
            guard let a = s.arsiv.first(where: { $0.id == istek.arsivId }) else { return hata("Sohbet bulunamadı") }
            veriGonder(metin: a.ozet, mesajlar: a.mesajlar)
        case .sohbeteDevam:
            guard let a = s.arsiv.first(where: { $0.id == istek.arsivId }) else { return hata("Sohbet bulunamadı") }
            s.sohbeteDevamEt(a); tamam()
        case .arsivSil:
            guard let a = s.arsiv.first(where: { $0.id == istek.arsivId }) else { return hata("Sohbet bulunamadı") }
            s.arsivSil(a); tamam()

        // Öneri / izin
        case .aksiyonAl:
            let liste = istek.kartId != nil ? (kart?.mesajlar ?? []) : s.sohbet
            guard let mid = istek.mesajId, let m = liste.first(where: { $0.id == mid }),
                  let a = m.aksiyonlar?.first(where: { $0.id == istek.aksiyonId }) else { return hata("Öneri bulunamadı") }
            s.aksiyonBaslat(a, mesaj: mid, kart: istek.kartId); tamam()
        case .soruCevap:
            guard let sid = istek.soruId,
                  let soru = s.sohbet.last(where: { $0.terminalSorusu?.id == sid })?.terminalSorusu else { return hata("Soru bulunamadı") }
            let secim = istek.secimNo.flatMap { no in soru.secenekler.first { $0.no == no } }
            s.terminalSorusunuCevapla(sid, secim: secim)
            let sonuc = s.sohbet.last(where: { $0.terminalSorusu?.id == sid })?.terminalSorusu?.cevap
            sonuc == "geçersiz" ? hata("Ekranda bu soru artık yok; gönderilmedi.") : tamam()

        // Şimdi
        case .dusun: Task { await s.dusun() }; tamam()
        case .brifing: Task { await s.gunBrifingi() }; tamam()
        case .bekciTara: Task { await s.bekciTara() }; tamam()
        case .donus:
            guard let p = istek.proje else { return hata("Proje yok") }
            s.projeDonusKontrol(p, zorla: true); tamam()
        case .duraklat: s.duraklat(dakika: istek.sure.map { Int($0) }); tamam()
        case .devamEt: s.devamEt(); tamam()
        case .olaylar:
            veriGonder(metin: Brain.olayOzeti(s.sonOlaylar()))

        // Kartlar
        case .kartYaz:
            guard let kart, let m = istek.metin, !m.isEmpty else { return hata("Kart bulunamadı") }
            s.kartaYaz(kart, m); tamam()
        case .kartIslem:
            guard let kart else { return hata("Kart bulunamadı") }
            switch istek.islem {
            case "onayla": s.onayla(kart)
            case "reddet": s.reddet(kart, neden: istek.metin)
            case "gec": s.reddet(kart)
            case "tamamla": s.soruyuTamamla(kart)
            case "yaptim": s.yaptim(kart)
            case "ertele": s.ertele(kart, sure: istek.sure)
            case "ertelemeyiKaldir": s.ertelemeyiKaldir(kart)
            case "kendiOnerisi": s.kendiOnerisiyleKapat(kart, metin: istek.metin)
            case "aksiyonTaslagi": return veriGonder(metin: s.kartAksiyonTaslagi(kart))
            default: return hata("Bilinmeyen işlem")
            }
            tamam()
        case .kartAksiyon:
            guard let kart, let m = istek.metin, !m.isEmpty else { return hata("Kart bulunamadı") }
            s.kartAksiyonu(kart, istek: m); tamam()
        case .kartGuncelle:
            guard let k = istek.kart, s.kartlar.contains(where: { $0.id == k.id }) else { return hata("Kart bulunamadı") }
            s.kartGuncelle(k); tamam()

        // Yapılacaklar
        case .gorevEkle:
            guard let b = istek.metin?.trimmingCharacters(in: .whitespacesAndNewlines), !b.isEmpty else { return hata("Boş iş") }
            let hergun = istek.hergun ?? false
            s.gorevEkle(Gorev(baslik: b, tarih: hergun ? nil : (istek.saat != nil ? Tarih.bugun : nil),
                              saat: istek.saat, tekrar: hergun ? "gunluk" : nil))
            tamam()
        case .gorevDegistir:
            guard let g = s.gorevler.first(where: { $0.id == istek.gorevId }) else { return hata("İş bulunamadı") }
            s.gorevDegistir(g); tamam()
        case .gorevSil:
            guard let g = s.gorevler.first(where: { $0.id == istek.gorevId }) else { return hata("İş bulunamadı") }
            s.gorevSil(g); tamam()

        // Terminal
        case .terminalEkran:
            guard let terminal else { return hata("Terminal bulunamadı") }
            guard let e = t.ekran(terminal, satir: 400) else { return veriGonder(metin: terminal.bitti ? "[kapandı]" : "Ekran okunamadı") }
            // Sondaki boş satırları at
            var satirlar = e.components(separatedBy: "\n")
            while let son = satirlar.last, son.trimmingCharacters(in: .whitespaces).isEmpty { satirlar.removeLast() }
            veriGonder(metin: satirlar.joined(separator: "\n"))
        case .terminalYaz:
            guard let terminal, let m = istek.metin else { return hata("Terminal bulunamadı") }
            t.yaz(terminal, m); tamam()
        case .terminalTus:
            guard let terminal, let k = istek.tus else { return hata("Terminal bulunamadı") }
            t.tusGonder(terminal, k); tamam()
        case .terminalKapat:
            guard let terminal else { return hata("Terminal bulunamadı") }
            t.kapat(terminal); tamam()
        case .yeniKabuk:
            let o = t.yeniKabuk(proje: istek.proje)
            gonder(UzakYanit(tip: .veri, istekId: id, metin: o.id), i)
        case .terminalDevam:
            guard let k = t.kayiplar.first(where: { $0.id == istek.terminalId }) else { return hata("Oturum bulunamadı") }
            t.devamEt(k); tamam()
        case .terminalUnut:
            guard let k = t.kayiplar.first(where: { $0.id == istek.terminalId }) else { return hata("Oturum bulunamadı") }
            t.unut(k); tamam()
        case .canliBaslat:
            guard let terminal, !terminal.bitti else { return hata("Terminal bulunamadı") }
            i.canlilar[terminal.id]?.bitir()
            guard let c = CanliYayin(terminalId: terminal.id, sutun: istek.sutun ?? 80, satir: istek.satir ?? 40) else {
                return hata("Canlı terminal için Mac'te tmux gerekiyor")
            }
            let tid = terminal.id
            c.veriGeldi = { [weak self, weak i] baytlar in
                guard let self, let i else { return }
                MainActor.assumeIsolated { self.gonder(CanliCerceve.paketle(tid, baytlar), i, ikili: true) }
            }
            c.bitti = { [weak self, weak i] in
                guard let self, let i else { return }
                MainActor.assumeIsolated {
                    i.canlilar[tid] = nil
                    self.gonder(UzakYanit(tip: .canliBitti, metin: tid), i)
                }
            }
            i.canlilar[tid] = c
            tamam()
        case .canliBoyut:
            guard let tid = istek.terminalId, let c = i.canlilar[tid] else { return hata("Canlı yayın yok") }
            c.boyutla(sutun: istek.sutun ?? 80, satir: istek.satir ?? 40); tamam()
        case .canliBitir:
            if let tid = istek.terminalId { i.canlilar.removeValue(forKey: tid)?.bitir() }
            tamam()
        case .projeler:
            veriGonder(liste: YeniTerminalMenusu.projeAdlari())

        // Ben
        case .ben:
            veriGonder(metin: Memory.oku(Paths.ben), metin2: Memory.oku(Paths.ogrenilenler))
        case .benKaydet:
            guard let m = istek.metin else { return hata("Boş") }
            Memory.yaz(Paths.ben, m); tamam()
        case .ayarlarKaydet:
            guard let a = istek.ayarlar else { return hata("Ayar yok") }
            s.ayarlar.gunlukSoruLimiti = min(max(a.gunlukSoruLimiti, 0), 15)
            s.ayarlar.dusunmeAraligiDk = min(max(a.dusunmeAraligiDk, 15), 240)
            let modeller = ["haiku", "sonnet", "opus"]
            if modeller.contains(a.dusunmeModeli) { s.ayarlar.dusunmeModeli = a.dusunmeModeli }
            if modeller.contains(a.sohbetModeli) { s.ayarlar.sohbetModeli = a.sohbetModeli }
            s.ayarlar.sabahBrifingi = a.sabahBrifingi
            s.ayarlar.bekciAktif = a.bekciAktif
            let mailAcildi = a.mailAktif && !s.ayarlar.mailAktif
            s.ayarlar.mailAktif = a.mailAktif
            JSONDosya.yaz(Paths.ayarlar, s.ayarlar)
            if mailAcildi { s.mailTara() }
            tamam()

        // Gece Ajanı
        case .geceBaslat:
            let g = GeceAjani.shared
            if let h = g.baslat(projeler: istek.projeler ?? [], gorev: istek.metin, sabah: istek.zaman ?? g.varsayilanSabah()) {
                return hata(h)
            }
            tamam()
        case .geceDurdur:
            GeceAjani.shared.durdur(); tamam()
        case .geceKarar:
            guard let gece = istek.gece, let o = istek.oneriId else { return hata("Öneri yok") }
            switch istek.islem {
            case "uygula":
                Task {
                    if let h = await GeceAjani.shared.uygula(o, gece: gece) { hata(h) } else { tamam() }
                }
            case "reddet": GeceAjani.shared.reddet(o, gece: gece); tamam()
            case "konus": GeceAjani.shared.konus(o, gece: gece); tamam()
            default: hata("Bilinmeyen işlem")
            }
        case .geceOneri:
            guard let o = istek.oneriId.flatMap(UUID.init(uuidString:)) else { return hata("Öneri yok") }
            let g = GeceAjani.shared
            switch istek.islem {
            case "isle":
                Task {
                    switch await g.oneriIsle(o) {
                    case .hata(let m): hata(m)
                    case let sonuc: veriGonder(metin: sonuc.metin)
                    }
                }
            case "vazgec": g.oneriVazgec(o); tamam()
            case "kaldir": g.oneriKaldir(o); tamam()
            default: hata("Bilinmeyen işlem")
            }
        case .geceArsivle:
            guard let gece = istek.gece else { return hata("Gece yok") }
            Task {
                if let h = await GeceAjani.shared.arsivle(gece) { hata(h) } else { tamam() }
            }
        case .geceGunlugu:
            guard let gece = istek.gece else { return hata("Gece yok") }
            gonder(UzakYanit(tip: .veri, istekId: id, geceOlaylari: Array(GeceAjani.olaylariOku(gece).suffix(1500))), i)
        case .geceYama:
            guard let gece = istek.gece, let o = istek.oneriId,
                  let isId = GeceAjani.oku(gece)?.rapor?.oneriler.first(where: { $0.id == o })?.isId else { return hata("Yama yok") }
            veriGonder(metin: String(GeceAjani.shared.yama(isId, gece: gece).prefix(200_000)))
        }
    }

    /// Telefondan canlı terminale gelen tuşlar
    private func canliGirdi(_ veri: Data, _ i: Istemci) {
        guard i.dogrulandi, let (tid, baytlar) = CanliCerceve.ac(veri), let c = i.canlilar[tid] else { return }
        c.yaz(baytlar)
    }

    private func dogrula(_ istek: UzakIstek, _ i: Istemci) {
        // Kaba kuvvete karşı: dakikada en fazla 5 hatalı deneme
        hataliDenemeler.removeAll { Date.now.timeIntervalSince($0) > 60 }
        guard istek.tip == .merhaba, hataliDenemeler.count < 5,
              let beklenen = Telefon.shared.kayit?.token, let gelen = istek.token,
              Self.esit(Data(beklenen.utf8), Data(gelen.utf8)) else {
            hataliDenemeler.append(.now)
            gonder(UzakYanit(tip: .hata, mesaj: "Eşleme geçersiz; Mac'teki QR kodu yeniden tara."), i)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.kapat(i) }
            return
        }
        i.dogrulandi = true
        i.cihaz = istek.cihaz ?? "iPhone"
        Telefon.shared.bagliCihazlar = istemciler.values.filter(\.dogrulandi).map(\.cihaz)
        gonder(UzakYanit(tip: .durum, durum: durum()), i)
    }

    /// Sabit süreli karşılaştırma (anahtarı zamanlamayla tahmin etmeyi zorlaştırır)
    private static func esit(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    // MARK: Durum

    private func durum() -> UzakDurum {
        let s = AppState.shared
        let t = TerminalYonetici.shared
        let gecmis = s.kartlar.filter { $0.durum != .bekliyor }.suffix(30)
        let ay = s.ayarlar
        return UzakDurum(
            macAdi: Host.current().localizedName ?? "Mac",
            sohbet: Array(s.sohbet.suffix(80)),
            sohbetBekliyor: s.sohbetBekliyor,
            arsiv: s.arsiv.prefix(60).map { UzakArsiv(id: $0.id, baslik: $0.baslik, ozet: $0.ozet, bitis: $0.bitis,
                                                     mesajSayisi: $0.mesajlar.count) },
            terminaller: t.oturumlar.map { o in
                let durum: String
                if o.soru != nil { durum = "izin bekliyor" }
                else {
                    switch (o.tur, o.durum) {
                    case (_, .kapandi): durum = "kapandı"
                    case (.kabuk, _): durum = "açık"
                    case (.claude, .sirasende): durum = "sıra sende"
                    case (.claude, _): durum = "çalışıyor"
                    }
                }
                return UzakTerminal(id: o.id, ad: o.ad, kabuk: o.tur == .kabuk, durum: durum, istek: o.istek)
            },
            kayipTerminaller: t.kayiplar.map { UzakTerminal(id: $0.id, ad: $0.proje ?? "Projeler", kabuk: $0.tur == .kabuk,
                                                            durum: "kapandı", istek: $0.istek) },
            kartlar: s.kartlar.filter { $0.durum == .bekliyor } + gecmis,
            kartBekliyor: Array(s.kartBekliyor),
            bekleyenKart: s.bekleyenKartlar.count,
            gorevler: s.gorevler,
            bugun: Tarih.bugun,
            simdi: s.simdiMetni,
            simdiProje: s.simdi?.proje,
            durumNotu: s.durumNotu,
            sonDusunme: s.sonDusunme,
            dusunuyor: s.dusunuyor,
            sonHata: s.sonHata,
            brifingHazirlaniyor: s.brifingHazirlaniyor,
            duraklatBitis: s.duraklatildi ? s.duraklatBitis : nil,
            bugunProjeler: s.bugunProjeler.prefix(8).map { UzakProjeSure(ad: $0.0, dakika: $0.1) },
            haftalikOdak: s.haftalikOdak.map { UzakProjeSure(ad: Tarih.kisaGun($0.0), dakika: $0.1) },
            simdiBaslangic: s.duraklatildi || s.simdi?.bosta == true ? nil : s.simdi?.basladi,
            bekci: s.bekciBulgulari.map { UzakBulgu(id: $0.anahtar, proje: $0.proje, baslik: $0.baslik,
                                                    aciklama: $0.aciklama, oncelik: $0.oncelik) },
            bekciTariyor: s.bekciTariyor,
            sonBekciTarama: s.sonBekciTarama,
            ayarlar: UzakAyarlar(gunlukSoruLimiti: ay.gunlukSoruLimiti, dusunmeAraligiDk: ay.dusunmeAraligiDk,
                                 dusunmeModeli: ay.dusunmeModeli, sohbetModeli: ay.sohbetModeli,
                                 sabahBrifingi: ay.sabahBrifingi, bekciAktif: ay.bekciAktif, mailAktif: ay.mailAktif),
            beyinDurumu: s.beyinDurumu.rawValue,
            beyinNotu: s.beyinNotu,
            hookKurulu: s.hookKurulu,
            erisimIzni: s.erisimIzni,
            gece: GeceAjani.shared.calisma,
            geceOnerileri: GeceAjani.shared.gorevOnerileri)
    }

    private func yayinla() {
        let hedefler = istemciler.values.filter(\.dogrulandi)
        guard !hedefler.isEmpty, let veri = try? JSONEncoder().encode(UzakYanit(tip: .durum, durum: durum())),
              veri != sonGonderilen else { return }
        sonGonderilen = veri
        for i in hedefler { gonder(veri, i) }
    }

    // MARK: Adres süzgeci

    nonisolated static func izinliAdres(_ uc: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = uc else { return false }
        switch host {
        case .ipv4(let a):
            let b = [UInt8](a.rawValue)
            guard b.count == 4 else { return false }
            return b[0] == 127 || (b[0] == 100 && (b[1] & 0xC0) == 64)     // loopback, Tailscale CGNAT
        case .ipv6(let a):
            let b = [UInt8](a.rawValue)
            guard b.count == 16 else { return false }
            if b == [UInt8](repeating: 0, count: 15) + [1] { return true }   // ::1
            if b[0..<6] == [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0] { return true } // Tailscale ULA
            // IPv4'e eşlenmiş IPv6 (::ffff:a.b.c.d)
            if b[0..<12] == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff] {
                return b[12] == 127 || (b[12] == 100 && (b[13] & 0xC0) == 64)
            }
            return false
        default:
            return false
        }
    }
}
