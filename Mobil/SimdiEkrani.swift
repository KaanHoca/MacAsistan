import SwiftUI

/// Mac'teki "Şimdi" gösterge panelinin telefondaki hâli
struct SimdiEkrani: View {
    @EnvironmentObject var baglanti: Baglanti
    @State private var benAcik = false
    @State private var tumBulgular = false

    private var v: UzakDurum? { baglanti.veri }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let v {
                        if let b = v.duraklatBitis { duraklatmaBandi(b) }
                        if !v.hookKurulu || !v.erisimIzni { kurulumUyarisi(v) }
                        suAn(v)
                        GeceKarti()
                        odak(v)
                        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                            GridRow { sorular(v); gorevler(v) }
                            GridRow { claude(v); bekci(v) }
                        }
                        siradaki(v)
                        if !v.bugunProjeler.isEmpty { projeler(v) }
                        let isler = v.terminaller.filter { !$0.kabuk && $0.durum != "kapandı" }
                        if !isler.isEmpty { claudeListesi(isler) }
                        if !v.bekci.isEmpty { bekciListesi(v) }
                    } else {
                        ContentUnavailableView("Mac'ten bilgi bekleniyor", systemImage: "desktopcomputer",
                                               description: Text("Bağlantı kurulunca Mac'te neler olduğu burada görünecek."))
                            .padding(.top, 60)
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Şimdi")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { benAcik = true } label: { Image(systemName: "person.crop.circle") }
                }
                ToolbarItem(placement: .topBarTrailing) { duraklatMenusu }
            }
            .sheet(isPresented: $benAcik) { BenEkrani() }
            .navigationDestination(isPresented: $baglanti.geceAcilsin) { GeceEkrani() }
            #if DEBUG
            .onAppear { if ProcessInfo.processInfo.environment["MACASISTAN_SEKME"] == "Ben" { benAcik = true } }
            #endif
            .mobilCerceve()
        }
    }

    // MARK: Şu an

    private func suAn(_ v: UzakDurum) -> some View {
        Kutu(baslik: "Şu an", ikon: "waveform.path.ecg") {
            HStack(alignment: .firstTextBaseline) {
                Text(v.simdi).font(.title3.weight(.semibold)).lineLimit(2)
                Spacer()
                if let b = v.simdiBaslangic {
                    Text(b, style: .relative).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if let n = v.durumNotu { Text(markdown(n)).font(.callout).foregroundStyle(.secondary) }
            if let h = v.sonHata { Label(h, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red) }
            HStack(spacing: 8) {
                Button { baglanti.yap(UzakIstek(tip: .dusun)) } label: {
                    Label(v.dusunuyor ? "Düşünüyor…" : "Düşün", systemImage: "sparkles")
                }
                .disabled(v.dusunuyor)
                Button { baglanti.yap(UzakIstek(tip: .brifing)) } label: {
                    Label(v.brifingHazirlaniyor ? "Hazırlanıyor…" : "Brifing", systemImage: "sun.horizon")
                }
                .disabled(v.brifingHazirlaniyor)
                if let p = v.simdiProje {
                    Button { baglanti.yap(UzakIstek(tip: .donus, proje: p)) } label: {
                        Label("Nerede kaldım", systemImage: "arrow.uturn.backward.circle")
                    }
                }
            }
            .buttonStyle(.bordered).controlSize(.small)
        }
    }

    private func duraklatmaBandi(_ b: Date) -> some View {
        HStack {
            Label("Gözlem \(MTarih.gunSaat(b))'e kadar duraklatıldı", systemImage: "pause.circle.fill").font(.callout)
            Spacer()
            Button("Devam et") { baglanti.yap(UzakIstek(tip: .devamEt)) }.controlSize(.small)
        }
        .padding(10)
        .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
    }

    private func kurulumUyarisi(_ v: UzakDurum) -> some View {
        Kutu(baslik: "Mac'te eksik", ikon: "exclamationmark.triangle") {
            if !v.hookKurulu { Text("Claude Code hook'ları kurulu değil.").font(.callout) }
            if !v.erisimIzni { Text("Erişilebilirlik izni yok; pencere başlıkları okunamıyor.").font(.callout) }
        }
    }

    // MARK: Odak

    private func odak(_ v: UzakDurum) -> some View {
        Kutu(baslik: "Bugünkü odak", ikon: "timer") {
            HStack(alignment: .bottom, spacing: 16) {
                Text(MTarih.sure(v.bugunProjeler.reduce(0) { $0 + $1.dakika }))
                    .font(.system(size: 40, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 8)
                MobilHaftaGrafigi(gunler: v.haftalikOdak).frame(width: 150)
            }
        }
    }

    // MARK: Kutucuklar

    private func sorular(_ v: UzakDurum) -> some View {
        let bekleyen = v.kartlar.filter { $0.durum == .bekliyor && !$0.ertelendi }
        let ertelenen = v.kartlar.filter { $0.durum == .bekliyor && $0.ertelendi }.count
        return MobilKutucuk(etiket: "Sorular", deger: bekleyen.count, ikon: "questionmark.bubble",
                            alt: bekleyen.last?.baslik ?? (ertelenen > 0 ? "\(ertelenen) ertelenmiş" : "Bekleyen yok")) {
            baglanti.sekmeIstegi = .kartlar
        }
    }

    private func bugunkuGorevler(_ v: UzakDurum) -> [Gorev] {
        v.gorevler.filter { !$0.tamam(bugun: v.bugun) && $0.saat != nil && ($0.tekrar == "gunluk" || $0.tarih == nil || $0.tarih == v.bugun) }
            .sorted { ($0.saat ?? "") < ($1.saat ?? "") }
    }

    private func gorevler(_ v: UzakDurum) -> some View {
        let simdi = MTarih.saat(.now)
        let liste = bugunkuGorevler(v)
        let sonraki = liste.first { ($0.saat ?? "") >= simdi }
        let acik = v.gorevler.filter { !$0.tamam(bugun: v.bugun) }.count
        return MobilKutucuk(etiket: "Yapılacaklar", deger: acik, ikon: "checklist",
                            alt: sonraki.map { "\($0.saat ?? "") · \($0.baslik)" } ?? "Bugün saatli iş yok") {
            baglanti.sekmeIstegi = .gorevler
        }
    }

    private func claude(_ v: UzakDurum) -> some View {
        let isler = v.terminaller.filter { !$0.kabuk && $0.durum != "kapandı" }
        let izin = isler.filter { $0.durum == "izin bekliyor" }.count
        let calisan = isler.filter { $0.durum == "çalışıyor" }.count
        let sirasende = isler.filter { $0.durum == "sıra sende" }.count
        var parca: [String] = []
        if izin > 0 { parca.append("\(izin) izin") }
        if sirasende > 0 { parca.append("\(sirasende) sıra sende") }
        return MobilKutucuk(etiket: "Claude Code", deger: calisan, birim: "çalışıyor", ikon: "terminal",
                            alt: parca.isEmpty ? (isler.isEmpty ? "Açık iş yok" : "Hepsi bekliyor") : parca.joined(separator: " · "),
                            durum: izin > 0 ? .uyari : nil) {
            if let o = isler.first(where: { $0.durum == "izin bekliyor" }) { baglanti.acilacakTerminal = o.id }
            else { baglanti.sekmeIstegi = .terminal }
        }
    }

    private func bekci(_ v: UzakDurum) -> some View {
        let acil = v.bekci.filter { $0.oncelik == 0 }.count
        let onemli = v.bekci.filter { $0.oncelik == 1 }.count
        return MobilKutucuk(etiket: "Bekçi", deger: acil + onemli, birim: acil > 0 ? "\(acil) acil" : "bulgu",
                            ikon: "shield.lefthalf.filled",
                            alt: v.bekciTariyor ? "Taranıyor…" : v.sonBekciTarama.map { "Son tarama \(MTarih.saat($0))" } ?? "Taranmadı",
                            durum: acil > 0 ? .acil : onemli > 0 ? .uyari : nil) {
            baglanti.yap(UzakIstek(tip: .bekciTara))
        }
    }

    // MARK: Sıradaki

    private func siradaki(_ v: UzakDurum) -> some View {
        let simdi = MTarih.saat(.now)
        let liste = bugunkuGorevler(v)
        let kart = v.kartlar.last { $0.durum == .bekliyor && !$0.ertelendi }
        return Kutu(baslik: "Sıradaki", ikon: "list.bullet.clipboard") {
            if liste.isEmpty && kart == nil {
                Text("Bugün için saatli iş ya da bekleyen soru yok.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(liste.prefix(4)) { g in
                let gecti = (g.saat ?? "") < simdi
                HStack(spacing: 8) {
                    Button { baglanti.yap(UzakIstek(tip: .gorevDegistir, gorevId: g.id)) } label: { Image(systemName: "circle") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                    Text(g.saat ?? "").font(.callout.monospacedDigit()).foregroundStyle(gecti ? .orange : .secondary)
                    Text(g.baslik).font(.callout).lineLimit(1)
                    if gecti { Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange).accessibilityLabel("saati geçti") }
                }
            }
            if let kart {
                Button { baglanti.sekmeIstegi = .kartlar } label: {
                    HStack(spacing: 8) {
                        Image(systemName: kart.tur == .soru ? "questionmark.bubble" : "lightbulb").foregroundStyle(.secondary)
                        Text(kart.baslik).font(.callout).lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Projeler

    private func projeler(_ v: UzakDurum) -> some View {
        Kutu(baslik: "Bugün projeler", ikon: "folder") {
            let enCok = max(v.bugunProjeler.first?.dakika ?? 1, 1)
            ForEach(v.bugunProjeler.prefix(6), id: \.ad) { p in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(p.ad).font(.callout).lineLimit(1)
                        Spacer()
                        Text(MTarih.sure(p.dakika)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        Menu {
                            Button("Nerede kalmıştım?") { baglanti.yap(UzakIstek(tip: .donus, proje: p.ad)) }
                            Button("Terminal aç") {
                                Task {
                                    if let y = await baglanti.calistir(UzakIstek(tip: .yeniKabuk, proje: p.ad)), let id = y.metin {
                                        baglanti.acilacakTerminal = id
                                    }
                                }
                            }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                    MobilCubuk(oran: Double(p.dakika) / Double(enCok))
                }
            }
        }
    }

    // MARK: Claude Code işleri

    private func claudeListesi(_ isler: [UzakTerminal]) -> some View {
        Kutu(baslik: "Claude Code işleri", ikon: "terminal") {
            ForEach(isler) { t in
                Button { baglanti.acilacakTerminal = t.id } label: {
                    HStack(spacing: 8) {
                        Image(systemName: t.durum == "izin bekliyor" ? "lock.shield.fill"
                              : t.durum == "çalışıyor" ? "terminal.fill" : "checkmark.bubble.fill")
                            .foregroundStyle(t.durum == "izin bekliyor" ? .orange : t.durum == "çalışıyor" ? Color.accentColor : .green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.ad).font(.callout.weight(.semibold))
                            Text(t.istek).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text(t.durum).font(.caption)
                            .foregroundStyle(t.durum == "izin bekliyor" ? .orange : t.durum == "sıra sende" ? .green : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Bekçi

    private func bekciListesi(_ v: UzakDurum) -> some View {
        let sirali = v.bekci.sorted { $0.oncelik < $1.oncelik }
        return Kutu(baslik: "Bekçi bulguları", ikon: "shield.lefthalf.filled") {
            ForEach(Array(sirali.prefix(tumBulgular ? sirali.count : 3))) { b in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: b.oncelik == 0 ? "exclamationmark.octagon.fill" : b.oncelik == 1 ? "exclamationmark.triangle.fill" : "info.circle")
                        .foregroundStyle(b.oncelik == 0 ? Color.red : b.oncelik == 1 ? .orange : .secondary)
                        .accessibilityLabel(b.oncelik == 0 ? "Acil" : b.oncelik == 1 ? "Önemli" : "Bilgi")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(b.baslik).font(.callout.weight(.medium))
                        Text(b.aciklama).font(.caption).foregroundStyle(.secondary).lineLimit(tumBulgular ? nil : 2)
                    }
                }
            }
            if sirali.count > 3 {
                Button(tumBulgular ? "Daha az göster" : "Tümünü göster (\(sirali.count))") { tumBulgular.toggle() }.font(.caption)
            }
        }
    }

    private var duraklatMenusu: some View {
        Menu {
            if v?.duraklatBitis != nil {
                Button("Gözleme devam et") { baglanti.yap(UzakIstek(tip: .devamEt)) }
            } else {
                Button("30 dk duraklat") { baglanti.yap(UzakIstek(tip: .duraklat, sure: 30)) }
                Button("1 saat duraklat") { baglanti.yap(UzakIstek(tip: .duraklat, sure: 60)) }
                Button("Yarın sabaha kadar") { baglanti.yap(UzakIstek(tip: .duraklat)) }
            }
        } label: {
            Image(systemName: v?.duraklatBitis != nil ? "pause.circle.fill" : "pause.circle")
        }
        .disabled(baglanti.durum != .bagli)
    }
}

// MARK: - Panel parçaları

enum MobilDurum { case uyari, acil }

/// Sayı kutucuğu: etiket · değer · tek satır ayrıntı; durum rengi simge + yazıyla
struct MobilKutucuk: View {
    let etiket: String
    let deger: Int
    var birim: String? = nil
    let ikon: String
    let alt: String
    var durum: MobilDurum? = nil
    let eylem: () -> Void

    var body: some View {
        Button(action: eylem) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Label(etiket, systemImage: ikon).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    if let durum {
                        Label(durum == .acil ? "Acil" : "Dikkat",
                              systemImage: durum == .acil ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(durum == .acil ? .red : .orange)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(deger)").font(.system(size: 26, weight: .semibold)).foregroundStyle(.primary)
                    if let birim { Text(birim).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Text(alt).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

struct MobilCubuk: View {
    let oran: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.accentColor.opacity(0.15))
                Capsule().fill(Color.accentColor).frame(width: max(4, g.size.width * min(max(oran, 0), 1)))
            }
        }
        .frame(height: 6)
    }
}

/// Son 7 günün odağı: tek seri, bugün vurgulu
struct MobilHaftaGrafigi: View {
    let gunler: [UzakProjeSure]

    var body: some View {
        let enCok = max(gunler.map(\.dakika).max() ?? 1, 1)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(gunler.enumerated()), id: \.offset) { i, g in
                let bugun = i == gunler.count - 1
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(bugun ? Color.accentColor : Color.secondary.opacity(0.35))
                        .frame(height: max(3, 34 * CGFloat(g.dakika) / CGFloat(enCok)))
                    Text(g.ad).font(.system(size: 8)).foregroundStyle(bugun ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 48, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Son 7 gün odak: " + gunler.map { "\($0.ad) \(MTarih.sure($0.dakika))" }.joined(separator: ", "))
    }
}
