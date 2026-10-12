import SwiftUI

/// Mac'teki "Şimdi" sekmesi: şu an ne yapılıyor, düşün, brifing, bekçi, bugünün süreleri, son olaylar
struct SimdiEkrani: View {
    @EnvironmentObject var baglanti: Baglanti
    @State private var olaylar = ""
    @State private var benAcik = false

    private var v: UzakDurum? { baglanti.veri }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let v {
                        if v.duraklatBitis != nil || !v.hookKurulu || !v.erisimIzni { uyarilar(v) }
                        suAn(v)
                        hizliIslemler(v)
                        bekci(v)
                        if !v.bugunProjeler.isEmpty { bugun(v) }
                        Kutu(baslik: "Son 3 saat") {
                            Text(olaylar.isEmpty ? "Henüz olay yok." : olaylar)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(olaylar.isEmpty ? .secondary : .primary)
                                .textSelection(.enabled)
                        }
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
            .refreshable { await olaylariYukle() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { benAcik = true } label: { Image(systemName: "person.crop.circle") }
                }
                ToolbarItem(placement: .topBarTrailing) { duraklatMenusu }
            }
            .sheet(isPresented: $benAcik) { BenEkrani() }
            #if DEBUG
            .onAppear { if ProcessInfo.processInfo.environment["MACASISTAN_SEKME"] == "Ben" { benAcik = true } }
            #endif
            .mobilCerceve()
        }
        .task(id: baglanti.durum == .bagli) {
            // Görünür kaldıkça olay özetini 30 sn'de bir yenile
            while !Task.isCancelled {
                await olaylariYukle()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func olaylariYukle() async {
        if let y = await baglanti.sor(UzakIstek(tip: .olaylar)), let m = y.metin { olaylar = m }
    }

    // MARK: Parçalar

    private func uyarilar(_ v: UzakDurum) -> some View {
        Kutu(baslik: "Dikkat", ikon: "exclamationmark.triangle") {
            if let b = v.duraklatBitis {
                HStack {
                    Text("Gözlem \(MTarih.gunSaat(b))'e kadar duraklatıldı").font(.callout)
                    Spacer()
                    Button("Devam et") { baglanti.yap(UzakIstek(tip: .devamEt)) }.controlSize(.small)
                }
            }
            if !v.hookKurulu { Text("Mac'te Claude Code hook'ları kurulu değil.").font(.callout) }
            if !v.erisimIzni { Text("Mac'te Erişilebilirlik izni yok; pencere başlıkları okunamıyor.").font(.callout) }
        }
    }

    private func suAn(_ v: UzakDurum) -> some View {
        Kutu(baslik: "Şu an") {
            Text(v.simdi).font(.title3.weight(.semibold))
            if let n = v.durumNotu { Text(markdown(n)).foregroundStyle(.secondary) }
            HStack(spacing: 12) {
                if let d = v.sonDusunme {
                    Text("Son düşünme: \(MTarih.saat(d))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(v.dusunuyor ? "Düşünüyor…" : "Şimdi düşün") { baglanti.yap(UzakIstek(tip: .dusun)) }
                    .buttonStyle(.bordered).controlSize(.small).disabled(v.dusunuyor)
            }
            if let h = v.sonHata { Text(h).font(.caption).foregroundStyle(.red) }
        }
    }

    private func hizliIslemler(_ v: UzakDurum) -> some View {
        VStack(spacing: 8) {
            Button { baglanti.yap(UzakIstek(tip: .brifing)) } label: {
                Label(v.brifingHazirlaniyor ? "Hazırlanıyor…" : "Günün brifingi", systemImage: "sun.horizon")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).disabled(v.brifingHazirlaniyor)
            if let p = v.simdiProje {
                Button { baglanti.yap(UzakIstek(tip: .donus, proje: p)) } label: {
                    Label("\(p): nerede kalmıştım?", systemImage: "arrow.uturn.backward.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            Text("Brifing ve dönüş notları Sorular sekmesine kart olarak gelir.").font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func bekci(_ v: UzakDurum) -> some View {
        Kutu(baslik: "Proje bekçisi", ikon: "shield.lefthalf.filled") {
            if v.bekci.isEmpty {
                Text(v.sonBekciTarama == nil ? "Henüz tarama yapılmadı." : "Her şey yolunda görünüyor.").foregroundStyle(.secondary)
            } else {
                ForEach(v.bekci) { b in
                    HStack(alignment: .top, spacing: 8) {
                        Circle().fill(b.oncelik == 0 ? Color.red : b.oncelik == 1 ? .orange : .secondary)
                            .frame(width: 8, height: 8).padding(.top, 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(b.baslik).font(.callout.weight(.medium))
                            Text(b.aciklama).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            HStack {
                if let t = v.sonBekciTarama { Text("Son tarama: \(MTarih.saat(t))").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button(v.bekciTariyor ? "Taranıyor…" : "Şimdi tara") { baglanti.yap(UzakIstek(tip: .bekciTara)) }
                    .controlSize(.small).disabled(v.bekciTariyor)
            }
        }
    }

    private func bugun(_ v: UzakDurum) -> some View {
        Kutu(baslik: "Bugün") {
            let enCok = max(v.bugunProjeler.first?.dakika ?? 1, 1)
            ForEach(v.bugunProjeler, id: \.ad) { p in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(p.ad).font(.callout).lineLimit(1)
                        Spacer()
                        Text(MTarih.sure(p.dakika)).font(.caption).foregroundStyle(.secondary)
                    }
                    GeometryReader { g in
                        Capsule().fill(.tint.opacity(0.55))
                            .frame(width: max(4, g.size.width * CGFloat(p.dakika) / CGFloat(enCok)))
                    }
                    .frame(height: 6)
                }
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
