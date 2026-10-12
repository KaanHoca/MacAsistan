import SwiftUI

/// Mac'teki "Sorular" sekmesi: bekleyen soru/öneri kartları, ertelenenler, geçmiş
struct SorularEkrani: View {
    @EnvironmentObject var baglanti: Baglanti
    @State private var gecmisAcik = false

    private var kartlar: [Kart] { baglanti.veri?.kartlar ?? [] }
    private var bekleyen: [Kart] { kartlar.filter { $0.durum == .bekliyor && !$0.ertelendi } }
    private var ertelenen: [Kart] { kartlar.filter { $0.durum == .bekliyor && $0.ertelendi } }
    private var gecmis: [Kart] { kartlar.filter { $0.durum != .bekliyor } }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if bekleyen.isEmpty {
                        ContentUnavailableView("Şimdilik soru yok", systemImage: "checkmark.bubble",
                                               description: Text("Asistan bir şey merak ettiğinde ya da önerisi olduğunda burada görünecek."))
                            .padding(.top, 40)
                    }
                    ForEach(bekleyen.reversed()) { k in KartKarti(kart: k) }

                    if !ertelenen.isEmpty {
                        Kutu(baslik: "Ertelenenler (\(ertelenen.count))", ikon: "clock") {
                            ForEach(ertelenen) { k in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(k.baslik).font(.callout)
                                        if let b = k.erteleBitis {
                                            Text("\(MTarih.uzun(b)) geri gelecek").font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Button("Şimdi göster") { baglanti.yap(UzakIstek(tip: .kartIslem, kartId: k.id, islem: "ertelemeyiKaldir")) }
                                        .controlSize(.small)
                                }
                            }
                        }
                    }

                    if !gecmis.isEmpty {
                        DisclosureGroup("Geçmiş (\(gecmis.count))", isExpanded: $gecmisAcik) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(gecmis.reversed()) { k in gecmisSatiri(k) }
                            }
                            .padding(.top, 6)
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Sorular")
            .mobilCerceve()
        }
    }

    private func gecmisSatiri(_ k: Kart) -> some View {
        HStack(alignment: .top) {
            Image(systemName: k.durum == .reddedildi ? "xmark.circle"
                  : k.durum == .kendiOnerisi ? "person.crop.circle.badge.checkmark"
                  : k.durum == .yapildi ? "checkmark.seal" : "checkmark.circle")
                .foregroundStyle(k.durum == .reddedildi ? Color.secondary : k.durum == .kendiOnerisi ? .teal : .green)
            VStack(alignment: .leading, spacing: 2) {
                Text(k.baslik).font(.callout)
                if let c = k.cevap {
                    Text(k.durum == .kendiOnerisi ? "Senin önerin: \(c)" : c).font(.caption).foregroundStyle(.secondary)
                }
                if let r = k.redNedeni { Text("Red nedeni: \(r)").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
        }
    }
}

/// Tek bir kart: içerik, konuşma ve Mac'teki tüm eylemler
struct KartKarti: View {
    @EnvironmentObject var baglanti: Baglanti
    let kart: Kart

    private enum Alan { case yok, red, kendiOneri, aksiyon }
    @State private var alan: Alan = .yok
    @State private var mesaj = ""
    @State private var ek = ""              // red nedeni / kendi öneri / aksiyon isteği
    @State private var konusmaAcik = false
    @State private var duzenle = false

    private var bekliyor: Bool { baglanti.veri?.kartBekliyor.contains(kart.id) ?? false }
    private var bagli: Bool { baglanti.durum == .bagli }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ust
            icerik
            if kart.konusmaVar || bekliyor { konusma }
            if kart.tur == .soru || konusmaAcik || kart.konusmaVar { yazmaAlani }
            switch alan {
            case .red: ekAlan(yer: "Neden? (isteğe bağlı — asistan bundan öğrenir)", buton: "Reddet", renk: .red) {
                baglanti.yap(UzakIstek(tip: .kartIslem, metin: ek, kartId: kart.id, islem: "reddet"))
            }
            case .kendiOneri: ekAlan(yer: kart.kullaniciMesajlari.isEmpty ? "Senin önerin ne?" : "Önerin (boş bırakırsan konuşmadakiler kaydedilir)",
                                     buton: "Kaydet ve kapat", renk: .teal, bosOlabilir: !kart.kullaniciMesajlari.isEmpty) {
                baglanti.yap(UzakIstek(tip: .kartIslem, metin: ek, kartId: kart.id, islem: "kendiOnerisi"))
            }
            case .aksiyon: ekAlan(yer: "Claude Code ne yapsın?", buton: "Claude Code'da başlat", renk: .orange) {
                baglanti.yap(UzakIstek(tip: .kartAksiyon, metin: ek, kartId: kart.id))
            }
            case .yok: butonlar
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .disabled(!bagli)
        .sheet(isPresented: $duzenle) { KartDuzenle(kart: kart) }
    }

    // MARK: Parçalar

    private var ust: some View {
        HStack {
            Label(etiket, systemImage: ikon).font(.caption.bold()).foregroundStyle(renk)
            if let p = kart.proje { Text(p).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Text(MTarih.gunSaat(kart.olusturma)).font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var icerik: some View {
        Text(kart.baslik).font(.body.weight(.medium)).textSelection(.enabled)
        if !kart.aciklama.isEmpty {
            Text(markdown(kart.aciklama)).font(.callout)
                .foregroundStyle(kart.tur == .bilgi ? .primary : .secondary).textSelection(.enabled)
        }
        if let istek = kart.claudeIstek {
            Text("Claude Code'a: “\(istek)”").font(.caption).padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6))
        }
        if kart.tur == .gorev, kart.gorevTarih != nil || kart.gorevSaat != nil {
            Label([kart.gorevTarih, kart.gorevSaat].compactMap { $0 }.joined(separator: " "), systemImage: "clock").font(.caption)
        }
    }

    private var konusma: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(kart.mesajlar ?? []) { m in MobilBalon(mesaj: m, kart: kart.id) }
            if bekliyor {
                HStack(spacing: 6) { ProgressView(); Text("Düşünüyor…").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private var yazmaAlani: some View {
        HStack(alignment: .bottom) {
            TextField(kart.tur == .soru ? "Cevabın ya da sorun…" : "Bu konuda ne düşünüyorsun?", text: $mesaj, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...5)
            Button {
                let m = mesaj.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !m.isEmpty else { return }
                baglanti.yap(UzakIstek(tip: .kartYaz, metin: m, kartId: kart.id))
                mesaj = ""
            } label: { Image(systemName: "paperplane.fill") }
            .disabled(bekliyor || mesaj.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func ekAlan(yer: String, buton: String, renk: Color, bosOlabilir: Bool = true, _ eylem: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(yer, text: $ek, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...8)
            HStack {
                Button(buton) { eylem(); alan = .yok; ek = "" }
                    .buttonStyle(.borderedProminent).tint(renk)
                    .disabled(!bosOlabilir && ek.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Vazgeç") { alan = .yok; ek = "" }
            }
        }
    }

    private func islem(_ ad: String, sure: Double? = nil) {
        baglanti.yap(UzakIstek(tip: .kartIslem, kartId: kart.id, islem: ad, sure: sure))
    }

    private var erteleMenusu: some View {
        Menu {
            Button("1 saat") { islem("ertele", sure: 3600) }
            Button("Yarın sabah") { islem("ertele") }
            Button("3 gün") { islem("ertele", sure: 3 * 86400) }
            Button("1 hafta") { islem("ertele", sure: 7 * 86400) }
        } label: { Label("Ertele", systemImage: "clock.arrow.circlepath") }
    }

    /// Aksiyon isteği taslağını Mac'ten alır (kartın konuşmasından derlenir), düzenlemeye açar
    private func aksiyonAc() {
        Task {
            let y = await baglanti.calistir(UzakIstek(tip: .kartIslem, kartId: kart.id, islem: "aksiyonTaslagi"))
            ek = y?.metin ?? kart.claudeIstek ?? ""
            alan = .aksiyon
        }
    }

    @ViewBuilder private var butonlar: some View {
        let ana: (String, () -> Void)? = {
            switch kart.tur {
            case .soru: return ("Tamamla", { islem("tamamla") })
            case .bilgi: return ("Tamam", { islem("onayla") })
            case .gorev: return ("Ekle", { islem("onayla") })
            case .oneri: return (kart.claudeIstek == nil ? "Tamam" : "Onayla ve başlat", { islem("onayla") })
            }
        }()
        HStack {
            if let ana {
                Button(ana.0, action: ana.1).buttonStyle(.borderedProminent)
                    .disabled(bekliyor || (kart.tur == .soru && kart.kullaniciMesajlari.isEmpty))
            }
            if kart.tur == .soru {
                Button("Geç") { islem("gec") }.buttonStyle(.bordered)
            }
            Spacer()
            Menu {
                if kart.tur == .bilgi || (kart.tur == .oneri && kart.claudeIstek == nil) {
                    Button { aksiyonAc() } label: { Label("Aksiyon Al", systemImage: "play.fill") }
                }
                if kart.tur == .oneri || kart.tur == .gorev {
                    Button { islem("yaptim") } label: { Label("Yaptım", systemImage: "checkmark.seal") }
                    Button { alan = .kendiOneri } label: { Label("Önerimle kapat", systemImage: "person.fill.checkmark") }
                    Button { duzenle = true } label: { Label("Düzenle", systemImage: "pencil") }
                }
                if !kart.konusmaVar && !konusmaAcik && kart.tur != .soru {
                    Button { konusmaAcik = true } label: { Label("Konuş", systemImage: "bubble.left.and.bubble.right") }
                }
                erteleMenusu
                if kart.tur == .oneri || kart.tur == .gorev {
                    Divider()
                    Button(role: .destructive) { alan = .red } label: { Label("Reddet", systemImage: "xmark") }
                }
            } label: {
                Label("Diğer", systemImage: "ellipsis.circle").labelStyle(.iconOnly).font(.title3)
            }
            .disabled(bekliyor)
        }
    }

    // MARK: Görünüş

    private var etiket: String {
        switch kart.tur { case .soru: "SORU"; case .oneri: "ÖNERİ"; case .gorev: "YAPILACAK"; case .bilgi: "NOT" }
    }
    private var ikon: String {
        switch kart.tur { case .soru: "questionmark.bubble"; case .oneri: "lightbulb"; case .gorev: "checklist"; case .bilgi: "text.bubble" }
    }
    private var renk: Color {
        switch kart.tur { case .soru: .orange; case .oneri: .purple; case .gorev: .blue; case .bilgi: .teal }
    }
}

/// Öneri/yapılacak kartını düzenleme (Mac'teki "Düzenle")
private struct KartDuzenle: View {
    @EnvironmentObject var baglanti: Baglanti
    @Environment(\.dismiss) private var kapat
    let kart: Kart
    @State private var taslak: Kart

    init(kart: Kart) {
        self.kart = kart
        _taslak = State(initialValue: kart)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Başlık") { TextField("Başlık", text: $taslak.baslik, axis: .vertical) }
                if kart.tur == .oneri {
                    Section("Claude Code'a verilecek istek") {
                        TextField("Boş = aksiyon yok", text: Binding(get: { taslak.claudeIstek ?? "" },
                                                                    set: { taslak.claudeIstek = $0.isEmpty ? nil : $0 }), axis: .vertical)
                            .lineLimit(2...8)
                    }
                    Section("Proje") {
                        TextField("Proje", text: Binding(get: { taslak.proje ?? "" }, set: { taslak.proje = $0.isEmpty ? nil : $0 }))
                    }
                }
                if kart.tur == .gorev {
                    Section("Zaman") {
                        TextField("Tarih (yyyy-MM-dd)", text: Binding(get: { taslak.gorevTarih ?? "" },
                                                                     set: { taslak.gorevTarih = $0.isEmpty ? nil : $0 }))
                        TextField("Saat (HH:mm)", text: Binding(get: { taslak.gorevSaat ?? "" },
                                                               set: { taslak.gorevSaat = $0.isEmpty ? nil : $0 }))
                    }
                }
            }
            .navigationTitle("Kartı düzenle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { kapat() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        baglanti.yap(UzakIstek(tip: .kartGuncelle, kart: taslak))
                        kapat()
                    }
                }
            }
        }
    }
}
