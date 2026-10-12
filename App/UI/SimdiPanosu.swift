import SwiftUI

/// "Şimdi" sekmesi: günün gösterge paneli
struct SimdiView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var terminal = TerminalYonetici.shared
    @State private var tumBulgular = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !state.erisimIzni || !state.hookKurulu { KurulumUyari() }
                if state.duraklatildi, let b = state.duraklatBitis { duraklatmaBandi(b) }

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) { suAn.frame(maxWidth: .infinity); odak.frame(width: 300) }
                    VStack(spacing: 16) { suAn; odak }
                }

                // Geniş pencerede tek sıra, darda 2×2 (esnek ızgara boş sütunlar bırakıyordu)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { kutucuklar }.frame(minWidth: 4 * 160 + 36)
                    Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                        GridRow { sorularKutusu; gorevlerKutusu }
                        GridRow { claudeKutusu; bekciKutusu }
                    }
                }

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) { projeler.frame(maxWidth: .infinity); siradaki.frame(maxWidth: .infinity) }
                    VStack(spacing: 16) { projeler; siradaki }
                }

                if !claudeIsleri.isEmpty { claudeListesi }
                if !state.bekciBulgulari.isEmpty { bekciListesi }
            }
            .padding(20)
        }
    }

    @ViewBuilder private var kutucuklar: some View {
        sorularKutusu
        gorevlerKutusu
        claudeKutusu
        bekciKutusu
    }

    // MARK: Şu an

    private var suAn: some View {
        PanoKutu(baslik: "Şu an", ikon: "waveform.path.ecg") {
            HStack(alignment: .firstTextBaseline) {
                Text(state.simdiMetni).font(.title2.weight(.semibold)).lineLimit(2)
                Spacer()
                if let s = state.simdi, !s.bosta, !state.duraklatildi {
                    Text(s.basladi, style: .relative).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if let not = state.durumNotu {
                Text(LocalizedStringKey(not)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let h = state.sonHata { Label(h, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red) }
            HStack(spacing: 8) {
                Button { Task { await state.dusun() } } label: {
                    Label(state.dusunuyor ? "Düşünüyor…" : "Şimdi düşün", systemImage: "sparkles")
                }
                .disabled(state.dusunuyor)
                Button { Task { await state.gunBrifingi() } } label: {
                    Label(state.brifingHazirlaniyor ? "Hazırlanıyor…" : "Brifing", systemImage: "sun.horizon")
                }
                .disabled(state.brifingHazirlaniyor)
                if let p = state.simdi?.proje {
                    Button { state.projeDonusKontrol(p, zorla: true) } label: {
                        Label("Nerede kalmıştım?", systemImage: "arrow.uturn.backward.circle")
                    }
                    .help("\(p) için son durumu özetler")
                }
                Spacer()
                Menu {
                    Button("30 dakika") { state.duraklat(dakika: 30) }
                    Button("1 saat") { state.duraklat(dakika: 60) }
                    Button("Yarın sabaha kadar") { state.duraklat(dakika: nil) }
                } label: { Image(systemName: "pause.circle") }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Gözlemi duraklat")
                .disabled(state.duraklatildi)
            }
            .controlSize(.small)
            if let d = state.sonDusunme {
                Text("Son düşünme \(Tarih.saat.string(from: d))").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private func duraklatmaBandi(_ b: Date) -> some View {
        HStack {
            Label("Gözlem \(Tarih.saat.string(from: b))'e kadar duraklatıldı", systemImage: "pause.circle.fill")
            Spacer()
            Button("Devam et") { state.devamEt() }.controlSize(.small)
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Odak (panelin tek büyük sayısı) + son 7 gün

    private var bugunDk: Int { state.bugunProjeler.reduce(0) { $0 + $1.1 } }

    private var odak: some View {
        PanoKutu(baslik: "Bugünkü odak", ikon: "timer") {
            Text(Self.sure(bugunDk)).font(.system(size: 44, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
            HaftaGrafigi(gunler: state.haftalikOdak.map { (Tarih.kisaGun($0.0), $0.1) })
        }
    }

    static func sure(_ dk: Int) -> String { dk >= 60 ? "\(dk / 60) sa \(dk % 60) dk" : "\(dk) dk" }

    // MARK: Kutucuklar

    private var sorularKutusu: some View {
        let ertelenen = state.ertelenenKartlar.count
        return PanoKutucuk(etiket: "Sorular", deger: state.bekleyenKartlar.count, ikon: "questionmark.bubble",
                           alt: state.bekleyenKartlar.last?.baslik ?? (ertelenen > 0 ? "\(ertelenen) ertelenmiş" : "Bekleyen yok")) {
            state.sekme = .kartlar
        }
    }

    private var bugunkuGorevler: [Gorev] {
        state.acikGorevler.filter { $0.saat != nil && ($0.tekrar == "gunluk" || $0.tarih == nil || $0.tarih == Tarih.bugun) }
            .sorted { ($0.saat ?? "") < ($1.saat ?? "") }
    }

    private var gorevlerKutusu: some View {
        let simdi = Tarih.saat.string(from: .now)
        let sonraki = bugunkuGorevler.first { ($0.saat ?? "") >= simdi }
        let gecikmis = bugunkuGorevler.filter { ($0.saat ?? "") < simdi }.count
        let alt = sonraki.map { "\($0.saat ?? "") · \($0.baslik)" } ?? (gecikmis > 0 ? "\(gecikmis) saati geçmiş iş" : "Saatli iş yok")
        return PanoKutucuk(etiket: "Yapılacaklar", deger: state.acikGorevler.count, ikon: "checklist", alt: alt) {
            state.sekme = .gorevler
        }
    }

    private var claudeIsleri: [TerminalOturumu] { terminal.oturumlar.filter { $0.tur == .claude && !$0.bitti } }

    private var claudeKutusu: some View {
        let izin = claudeIsleri.filter { $0.soru != nil }.count
        let calisan = claudeIsleri.filter { $0.soru == nil && ($0.durum == .calisiyor || $0.durum == .basliyor) }.count
        let sirasende = claudeIsleri.count - izin - calisan
        var parcalar: [String] = []
        if izin > 0 { parcalar.append("\(izin) izin bekliyor") }
        if sirasende > 0 { parcalar.append("\(sirasende) sıra sende") }
        return PanoKutucuk(etiket: "Claude Code", deger: calisan, birim: "çalışıyor", ikon: "terminal",
                           alt: parcalar.isEmpty ? (claudeIsleri.isEmpty ? "Açık iş yok" : "Hepsi bekliyor") : parcalar.joined(separator: " · "),
                           durum: izin > 0 ? .uyari : nil) {
            if let o = claudeIsleri.first(where: { $0.soru != nil }) ?? claudeIsleri.first { terminal.secili = o.id }
            state.sekme = .terminal
        }
    }

    private var bekciKutusu: some View {
        let acil = state.bekciBulgulari.filter { $0.oncelik == 0 }.count
        let onemli = state.bekciBulgulari.filter { $0.oncelik == 1 }.count
        let alt = state.bekciTariyor ? "Taranıyor…"
            : state.sonBekciTarama.map { "Son tarama \(Tarih.saat.string(from: $0))" } ?? "Henüz taranmadı"
        return PanoKutucuk(etiket: "Proje bekçisi", deger: acil + onemli, birim: acil > 0 ? "\(acil) acil" : "bulgu",
                           ikon: "shield.lefthalf.filled", alt: alt,
                           durum: acil > 0 ? .acil : onemli > 0 ? .uyari : nil) {
            Task { await state.bekciTara() }
        }
        .help("Tıkla: şimdi tara")
    }

    // MARK: Bugün projeler

    private var projeler: some View {
        PanoKutu(baslik: "Bugün projeler", ikon: "folder") {
            if state.bugunProjeler.isEmpty {
                Text("Bugün henüz bir projede odak yok.").foregroundStyle(.secondary)
            } else {
                let enCok = max(state.bugunProjeler.first?.1 ?? 1, 1)
                ForEach(state.bugunProjeler.prefix(6), id: \.0) { p in
                    HStack(spacing: 8) {
                        Text(p.0).lineLimit(1).frame(width: 110, alignment: .leading)
                        CubukSatiri(oran: Double(p.1) / Double(enCok))
                        Text(Self.sure(p.1)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            .frame(width: 62, alignment: .trailing)
                        Menu {
                            Button("Nerede kalmıştım?") { state.projeDonusKontrol(p.0, zorla: true) }
                            Button("Terminal aç") { terminal.yeniKabuk(proje: p.0) }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                    .help("\(p.0): bugün \(Self.sure(p.1))")
                }
            }
        }
    }

    // MARK: Sıradaki

    private var siradaki: some View {
        PanoKutu(baslik: "Sıradaki", ikon: "list.bullet.clipboard") {
            let simdi = Tarih.saat.string(from: .now)
            if bugunkuGorevler.isEmpty && state.bekleyenKartlar.isEmpty {
                Text("Bugün için saatli iş ya da bekleyen soru yok.").foregroundStyle(.secondary)
            }
            ForEach(bugunkuGorevler.prefix(4)) { g in
                let gecti = (g.saat ?? "") < simdi
                HStack(spacing: 8) {
                    Button { state.gorevDegistir(g) } label: { Image(systemName: "circle") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Tamamlandı olarak işaretle")
                    Text(g.saat ?? "").font(.callout.monospacedDigit()).foregroundStyle(gecti ? .orange : .secondary)
                    Text(g.baslik).lineLimit(1)
                    if gecti { Label("geçti", systemImage: "clock.badge.exclamationmark").labelStyle(.iconOnly).foregroundStyle(.orange) }
                }
            }
            if let k = state.bekleyenKartlar.last {
                Button { state.sekme = .kartlar } label: {
                    HStack(spacing: 8) {
                        Image(systemName: k.tur == .soru ? "questionmark.bubble" : "lightbulb").foregroundStyle(.secondary)
                        Text(k.baslik).lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Claude Code işleri

    private var claudeListesi: some View {
        PanoKutu(baslik: "Claude Code işleri", ikon: "terminal") {
            ForEach(claudeIsleri) { o in ClaudeSatiri(oturum: o) }
        }
    }

    // MARK: Bekçi

    private var bekciListesi: some View {
        let sirali = state.bekciBulgulari.sorted { $0.oncelik < $1.oncelik }
        return PanoKutu(baslik: "Bekçi bulguları", ikon: "shield.lefthalf.filled") {
            ForEach(Array(sirali.prefix(tumBulgular ? sirali.count : 3)), id: \.anahtar) { b in
                HStack(alignment: .top, spacing: 8) {
                    OncelikIsareti(oncelik: b.oncelik)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(b.baslik).font(.callout.weight(.medium))
                        Text(b.aciklama).font(.caption).foregroundStyle(.secondary).lineLimit(tumBulgular ? nil : 2)
                    }
                }
            }
            if sirali.count > 3 {
                Button(tumBulgular ? "Daha az göster" : "Tümünü göster (\(sirali.count))") { tumBulgular.toggle() }
                    .buttonStyle(.link).font(.caption)
            }
        }
    }
}

// MARK: - Parçalar

/// Başlıklı panel kutusu
struct PanoKutu<Icerik: View>: View {
    let baslik: String
    let ikon: String
    @ViewBuilder var icerik: Icerik

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(baslik, systemImage: ikon).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            icerik
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

enum PanoDurumu { case uyari, acil }

/// Sayı kutucuğu: etiket · değer · tek satır ayrıntı. Durum rengi her zaman simge + yazıyla birlikte.
struct PanoKutucuk: View {
    let etiket: String
    let deger: Int
    var birim: String? = nil
    let ikon: String
    let alt: String
    var durum: PanoDurumu? = nil
    let eylem: () -> Void

    var body: some View {
        Button(action: eylem) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(etiket, systemImage: ikon).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if let durum {
                        Label(durum == .acil ? "Acil" : "Dikkat",
                              systemImage: durum == .acil ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(durum == .acil ? .red : .orange)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(deger)").font(.system(size: 28, weight: .semibold))
                    if let birim { Text(birim).font(.callout).foregroundStyle(.secondary) }
                }
                Text(alt).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

/// Tek serili yatay çubuk: dolu kısım vurgu rengi, iz aynı rengin açık tonu
struct CubukSatiri: View {
    let oran: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.accentColor.opacity(0.15))
                Capsule().fill(Color.accentColor).frame(width: max(4, g.size.width * min(max(oran, 0), 1)))
            }
        }
        .frame(height: 8)
    }
}

/// Son 7 günün odağı: tek seri, bugün vurgu renginde, önceki günler soluk
struct HaftaGrafigi: View {
    let gunler: [(String, Int)]

    var body: some View {
        let enCok = max(gunler.map(\.1).max() ?? 1, 1)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(gunler.enumerated()), id: \.offset) { i, g in
                let bugun = i == gunler.count - 1
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(bugun ? Color.accentColor : Color.secondary.opacity(0.35))
                        .frame(height: max(3, 46 * CGFloat(g.1) / CGFloat(enCok)))
                    Text(g.0).font(.system(size: 9)).foregroundStyle(bugun ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
                .help("\(g.0): \(SimdiView.sure(g.1))")
            }
        }
        .frame(height: 62, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Son 7 gün odak: " + gunler.map { "\($0.0) \(SimdiView.sure($0.1))" }.joined(separator: ", "))
    }
}

struct OncelikIsareti: View {
    let oncelik: Int
    var body: some View {
        Image(systemName: oncelik == 0 ? "exclamationmark.octagon.fill" : oncelik == 1 ? "exclamationmark.triangle.fill" : "info.circle")
            .foregroundStyle(oncelik == 0 ? Color.red : oncelik == 1 ? .orange : .secondary)
            .help(oncelik == 0 ? "Acil" : oncelik == 1 ? "Önemli" : "Bilgi")
    }
}

private struct ClaudeSatiri: View {
    @ObservedObject var oturum: TerminalOturumu

    var body: some View {
        Button {
            TerminalYonetici.shared.secili = oturum.id
            AppState.shared.sekme = .terminal
        } label: {
            HStack(spacing: 8) {
                Image(systemName: ikon.0).foregroundStyle(ikon.1)
                Text(oturum.ad).font(.callout.weight(.semibold)).lineLimit(1)
                Text(oturum.istek).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if oturum.soru != nil {
                    Text("izin bekliyor").font(.caption).foregroundStyle(.orange)
                } else if oturum.durum == .calisiyor, let b = oturum.calismaBaslangici {
                    Text(b, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                } else {
                    Text("sıra sende").font(.caption).foregroundStyle(.green)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var ikon: (String, Color) {
        if oturum.soru != nil { return ("lock.shield.fill", .orange) }
        if oturum.durum == .calisiyor || oturum.durum == .basliyor { return ("terminal.fill", .accentColor) }
        return ("checkmark.bubble.fill", .green)
    }
}
