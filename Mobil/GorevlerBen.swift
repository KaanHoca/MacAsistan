import SwiftUI

// MARK: - Yapılacaklar

/// Mac'teki "Yapılacaklar" sekmesi
struct GorevlerEkrani: View {
    @EnvironmentObject var baglanti: Baglanti
    @State private var yeni = ""
    @State private var saatVar = false
    @State private var saat = Date.now
    @State private var hergun = false
    @FocusState private var odak: Bool

    private var bugun: String { baglanti.veri?.bugun ?? "" }
    private var gorevler: [Gorev] { baglanti.veri?.gorevler ?? [] }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Yeni iş ekle…", text: $yeni, axis: .vertical)
                        .lineLimit(1...3)
                        .focused($odak)
                        .onSubmit(ekle)
                    Toggle("Saat", isOn: $saatVar)
                    if saatVar { DatePicker("Saat", selection: $saat, displayedComponents: .hourAndMinute) }
                    Toggle("Her gün", isOn: $hergun)
                    Button("Ekle", action: ekle).disabled(yeni.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                let acik = gorevler.filter { !$0.tamam(bugun: bugun) }
                let biten = gorevler.filter { $0.tamam(bugun: bugun) }
                Section("Açık (\(acik.count))") {
                    ForEach(acik) { g in satir(g) }
                }
                if !biten.isEmpty {
                    Section("Tamamlanan") {
                        ForEach(biten.suffix(30).reversed()) { g in satir(g) }
                    }
                }
            }
            .navigationTitle("Yapılacaklar")
            .disabled(baglanti.durum != .bagli)
            .mobilCerceve()
        }
    }

    private func satir(_ g: Gorev) -> some View {
        let tamam = g.tamam(bugun: bugun)
        return HStack {
            Button { baglanti.yap(UzakIstek(tip: .gorevDegistir, gorevId: g.id)) } label: {
                Image(systemName: tamam ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(tamam ? .green : .secondary)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                Text(g.baslik).strikethrough(tamam)
                HStack(spacing: 6) {
                    if g.tekrar == "gunluk" { Label("her gün", systemImage: "repeat") }
                    if let s = g.saat { Label(s, systemImage: "alarm") }
                    if let t = g.tarih, g.tekrar == nil { Text(t) }
                    if g.kaynak != "sen" { Text(g.kaynak).foregroundStyle(.purple) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .swipeActions {
            Button("Sil", role: .destructive) { baglanti.yap(UzakIstek(tip: .gorevSil, gorevId: g.id)) }
        }
    }

    private func ekle() {
        let b = yeni.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !b.isEmpty else { return }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        baglanti.yap(UzakIstek(tip: .gorevEkle, metin: b, saat: saatVar ? f.string(from: saat) : nil, hergun: hergun))
        yeni = ""
        odak = false
    }
}

// MARK: - Ben

/// Mac'teki "Ben" sekmesi: ben.md, asistanın öğrendikleri, ayarlar, Mac'in durumu, eşleme
struct BenEkrani: View {
    @EnvironmentObject var baglanti: Baglanti
    @Environment(\.dismiss) private var kapat
    @State private var ben = ""
    @State private var ogrenilen = ""
    @State private var yuklendi = false
    @State private var kaydedildi = false
    @State private var ayarlar: UzakAyarlar?
    @State private var eslemeSil = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $ben)
                        .font(.callout)
                        .frame(minHeight: 220)
                    Button(kaydedildi ? "Kaydedildi ✓" : "Kaydet") {
                        baglanti.yap(UzakIstek(tip: .benKaydet, metin: ben))
                        kaydedildi = true
                    }
                    .disabled(!yuklendi)
                } header: { Text("Kendini tanıt") } footer: {
                    Text("Asistan seni tanımak için bunu okur (Mac'teki ben.md).")
                }

                if !ogrenilen.isEmpty {
                    Section("Seni nasıl görüyorum") {
                        Text(markdown(ogrenilen)).font(.caption).textSelection(.enabled)
                    }
                }

                if let v = baglanti.veri, ayarlar != nil {
                    Section("Ayarlar") {
                        Stepper("Günde en fazla \(ayarlar!.gunlukSoruLimiti) soru", value: bag(\.gunlukSoruLimiti), in: 0...15)
                        Stepper("\(ayarlar!.dusunmeAraligiDk) dakikada bir düşün", value: bag(\.dusunmeAraligiDk), in: 15...240, step: 15)
                        Picker("Düşünme modeli", selection: bag(\.dusunmeModeli)) { modeller }
                        Picker("Sohbet modeli", selection: bag(\.sohbetModeli)) { modeller }
                        Toggle("Sabah brifingi", isOn: bag(\.sabahBrifingi))
                        Toggle("Proje bekçisi", isOn: bag(\.bekciAktif))
                        Toggle("Mail özeti", isOn: bag(\.mailAktif))
                    }
                    Section("Mac") {
                        LabeledContent("Bilgisayar", value: v.macAdi)
                        LabeledContent("Beyin (claude -p)") {
                            HStack(spacing: 6) {
                                Circle().fill(v.beyinDurumu == "iyi" ? Color.green : v.beyinDurumu == "hata" ? .red
                                              : v.beyinDurumu == "uyari" ? .orange : .gray).frame(width: 8, height: 8)
                                Text(v.beyinNotu ?? (v.beyinDurumu == "iyi" ? "Çalışıyor" : "Bilinmiyor")).lineLimit(2)
                            }
                        }
                        LabeledContent("Claude Code hook'ları", value: v.hookKurulu ? "Kurulu" : "Kurulu değil")
                        LabeledContent("Erişilebilirlik izni", value: v.erisimIzni ? "Var" : "Yok")
                    }
                }

                Section {
                    if let e = baglanti.esleme { LabeledContent("Eşlenen Mac", value: e.host) }
                    Button("Yeniden bağlan") { baglanti.kes(); baglanti.baglan() }
                    Button("Eşlemeyi kaldır", role: .destructive) { eslemeSil = true }
                } header: { Text("Bağlantı") }
            }
            .navigationTitle("Ben")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Bitti") { kapat() } } }
            .onChange(of: ben) { _, _ in kaydedildi = false }
            .confirmationDialog("Eşleme kaldırılsın mı?", isPresented: $eslemeSil, titleVisibility: .visible) {
                Button("Kaldır", role: .destructive) { baglanti.eslemeyiSil() }
            } message: { Text("Yeniden bağlanmak için Mac'teki QR kodu tekrar taraman gerekir.") }
            .mobilCerceve()
        }
        .task(id: baglanti.durum == .bagli) {
            guard baglanti.durum == .bagli else { return }
            if ayarlar == nil { ayarlar = baglanti.veri?.ayarlar }
            if !yuklendi, let y = await baglanti.sor(UzakIstek(tip: .ben)) {
                ben = y.metin ?? ""
                ogrenilen = y.metin2 ?? ""
                yuklendi = true
                kaydedildi = true
            }
        }
        .onChange(of: baglanti.veri?.ayarlar) { _, yeni in ayarlar = yeni }
    }

    @ViewBuilder private var modeller: some View {
        Text("Haiku").tag("haiku"); Text("Sonnet").tag("sonnet"); Text("Opus").tag("opus")
    }

    /// Değişen ayarı hemen Mac'e gönderir
    private func bag<T>(_ yol: WritableKeyPath<UzakAyarlar, T>) -> Binding<T> {
        Binding(get: { ayarlar![keyPath: yol] }, set: { yeni in
            ayarlar![keyPath: yol] = yeni
            baglanti.yap(UzakIstek(tip: .ayarlarKaydet, ayarlar: ayarlar))
        })
    }
}
