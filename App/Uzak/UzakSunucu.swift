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
        init(_ b: NWConnection) { baglanti = b }
    }

    private var dinleyici: NWListener?
    private var istemciler: [ObjectIdentifier: Istemci] = [:]
    private var izleme: Set<AnyCancellable> = []
    private var sonGonderilen: Data?
    private var hataliDenemeler: [Date] = []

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
        AppState.shared.objectWillChange.merge(with: TerminalYonetici.shared.objectWillChange)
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
        i.baglanti.cancel()
        istemciler[ObjectIdentifier(i)] = nil
        Telefon.shared.bagliCihazlar = istemciler.values.filter(\.dogrulandi).map(\.cihaz)
    }

    private func dinle(_ i: Istemci) {
        i.baglanti.receiveMessage { [weak self, weak i] veri, _, _, hata in
            MainActor.assumeIsolated {
                guard let self, let i else { return }
                if let veri, !veri.isEmpty { self.isle(veri, i) }
                if hata == nil, self.istemciler[ObjectIdentifier(i)] != nil { self.dinle(i) } else { self.kapat(i) }
            }
        }
    }

    private func gonder(_ y: UzakYanit, _ i: Istemci) {
        guard let veri = try? JSONEncoder().encode(y) else { return }
        gonder(veri, i)
    }

    private func gonder(_ veri: Data, _ i: Istemci) {
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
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
        let s = AppState.shared
        switch istek.tip {
        case .merhaba:
            gonder(UzakYanit(tip: .durum, durum: durum()), i)
        case .sohbetGonder:
            guard let m = istek.metin?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty else { break }
            guard !s.sohbetBekliyor else {
                gonder(UzakYanit(tip: .hata, mesaj: "Asistan önceki mesaja cevap yazıyor, biraz sonra tekrar dene."), i); return
            }
            s.gonder(m)
            gonder(UzakYanit(tip: .tamam), i)
        case .soruCevap:
            guard let id = istek.soruId,
                  let soru = s.sohbet.last(where: { $0.terminalSorusu?.id == id })?.terminalSorusu else {
                gonder(UzakYanit(tip: .hata, mesaj: "Soru bulunamadı"), i); return
            }
            let secim = istek.secimNo.flatMap { no in soru.secenekler.first { $0.no == no } }
            s.terminalSorusunuCevapla(id, secim: secim)
            let sonuc = s.sohbet.last(where: { $0.terminalSorusu?.id == id })?.terminalSorusu?.cevap
            gonder(sonuc == "geçersiz" ? UzakYanit(tip: .hata, mesaj: "Ekranda bu soru artık yok; gönderilmedi.")
                                        : UzakYanit(tip: .tamam), i)
        case .aksiyonAl:
            guard let mid = istek.mesajId, let aid = istek.aksiyonId,
                  let m = s.sohbet.first(where: { $0.id == mid }),
                  let a = m.aksiyonlar?.first(where: { $0.id == aid }) else {
                gonder(UzakYanit(tip: .hata, mesaj: "Öneri bulunamadı"), i); return
            }
            s.aksiyonBaslat(a, mesaj: mid)
            gonder(UzakYanit(tip: .tamam), i)
        case .apnsKaydet:
            guard let t = istek.apnsToken, !t.isEmpty else { break }
            Telefon.shared.cihazKaydet(ad: istek.cihaz ?? i.cihaz, apnsToken: t, ortam: istek.apnsOrtam ?? "development")
            gonder(UzakYanit(tip: .tamam), i)
        }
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
        return UzakDurum(
            macAdi: Host.current().localizedName ?? "Mac",
            sohbet: Array(s.sohbet.suffix(80)),
            sohbetBekliyor: s.sohbetBekliyor,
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
            bekleyenKart: s.bekleyenKartlar.count)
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
