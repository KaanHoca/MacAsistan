import SwiftUI

/// "Gece" sekmesi: Gece Ajanı'nı başlatma, gece boyunca durum, sabah raporu ve kararlar
struct GeceView: View {
    @ObservedObject private var gece = GeceAjani.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ust
                if !gece.gorevOnerileri.isEmpty { SohbetOnerileri() }
                // Son gece arşivlendiyse önce yeni geceyi başlatma kutusu
                let arsivde = gece.secili?.arsivlendi != nil
                if gece.calisma?.aktif != true && (gece.secili == nil || arsivde) { BaslatKutusu() }
                if let c = gece.secili {
                    if c.aktif { CalismaDurumu(c: c) }
                    if c.arsivlendi != nil {
                        ArsivKarti(c: c)
                    } else if let r = c.rapor {
                        RaporGorunumu(c: c, rapor: r)
                    } else if !c.aktif {
                        Text(c.not ?? "Bu gece rapor üretilmedi.").foregroundStyle(.secondary)
                        ArsivleDugmesi(c: c)
                    }
                    if !c.isler.isEmpty { IsListesi(c: c) }
                    GunlukGorunumu(c: c)
                }
                if gece.calisma?.aktif != true && gece.secili != nil && !arsivde { BaslatKutusu() }
            }
            .padding(20)
        }
    }

    private var ust: some View {
        HStack {
            Label("Gece Ajanı", systemImage: "moon.stars").font(.title2.weight(.semibold))
            Spacer()
            if gece.gecmis.count > 1 {
                Picker("Gece", selection: Binding(get: { gece.secili?.id ?? "" }, set: { gece.goster($0) })) {
                    ForEach(gece.gecmis, id: \.self) { Text(GeceView.ad($0)).tag($0) }
                }
                .frame(width: 220)
            }
        }
    }

    static func ad(_ id: String) -> String {
        let b = DateFormatter(); b.dateFormat = "yyyy-MM-dd_HHmm"
        guard let t = b.date(from: id) else { return id }
        let g = DateFormatter(); g.locale = Locale(identifier: "tr_TR"); g.dateFormat = "d MMMM EEEE HH:mm"
        return g.string(from: t)
    }
}

// MARK: - Başlat

private struct BaslatKutusu: View {
    @ObservedObject private var gece = GeceAjani.shared
    @State private var secilen: Set<String> = []
    @State private var gorev = ""
    @State private var sabah = Date.now
    @State private var hata: String?
    @State private var projeler: [String] = []

    var body: some View {
        PanoKutu(baslik: "Bu geceyi başlat", ikon: "play.circle") {
            Text("Seçtiğin projelerin kopyalarında çalışır; gerçek projelerine dokunmaz. Görev yazarsan onu yapar, boş bırakırsan projelerini inceler, kopyada denemeler yapar ve kararlarını sorgular. Sabah rapor ve onayına sunulan yamalar bırakır.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            Text("Projeler").font(.headline).padding(.top, 4)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(projeler, id: \.self) { p in
                    Toggle(p, isOn: Binding(get: { secilen.contains(p) },
                                            set: { if $0 { secilen.insert(p) } else { secilen.remove(p) } }))
                        .toggleStyle(.checkbox)
                }
            }

            Text("Görev (isteğe bağlı)").font(.headline).padding(.top, 4)
            TextEditor(text: $gorev)
                .font(.body)
                .frame(minHeight: 70, maxHeight: 160)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topLeading) {
                    if gorev.isEmpty {
                        Text("Boş bırakırsan serbest araştırma yapar. Örnek: \"Akoria'da giriş ekranına şifremi unuttum akışını ekle\"")
                            .foregroundStyle(.tertiary).padding(11).allowsHitTesting(false)
                    }
                }

            HStack(spacing: 16) {
                DatePicker("Sabah", selection: $sabah, displayedComponents: [.date, .hourAndMinute])
                    .frame(width: 260)
                HStack(spacing: 6) {
                    Text("Oturum sınırı")
                    Slider(value: $gece.ayar.oturumSiniri, in: 0.1...1, step: 0.1).frame(width: 140)
                    Text(oturumYuzdesi(gece.ayar.oturumSiniri)).monospacedDigit().frame(width: 44, alignment: .leading)
                }
                .help("Gece, Claude aboneliğinin her 5 saatlik oturumunun en fazla bu kadarını kullanır. Sınır dolunca oturum yenilenene kadar bekler, sonra devam eder. Haftalık kullanım %\(Int(GeceAjani.haftalikSinir * 100))'a ulaşırsa yeni iş başlatmaz.")
            }
            .padding(.top, 4)

            let isaretli = gece.gorevOnerileri.filter(\.secili)
            if !isaretli.isEmpty {
                Label("Sohbetten \(isaretli.count) görev bu geceye eklenecek\(Set(isaretli.compactMap(\.proje)).isEmpty ? "" : " (\(Set(isaretli.compactMap(\.proje)).sorted().joined(separator: ", ")) kendiliğinden seçilir)").",
                      systemImage: "bubble.left.and.text.bubble.right")
                    .font(.callout).foregroundStyle(.indigo)
            }
            if !gece.sarjda {
                Label("Mac pilde. Gece boyunca şarja tak; pil biterse Mac uyur ve işler yarım kalır.", systemImage: "battery.25")
                    .font(.callout).foregroundStyle(.orange)
            }
            Label("Kapağı kapatma: kapak kapanınca macOS Mac'i uyutur. Ekran kendiliğinden kararabilir, sorun değil.", systemImage: "laptopcomputer")
                .font(.caption).foregroundStyle(.secondary)
            if let hata { Label(hata, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }

            HStack {
                Spacer()
                Button {
                    hata = gece.baslat(projeler: projeler.filter(secilen.contains), gorev: gorev, sabah: sabah)
                    if hata == nil { gorev = "" }
                } label: { Label("Geceyi başlat", systemImage: "moon.zzz") }
                .buttonStyle(.borderedProminent)
                .disabled(secilen.isEmpty && !gece.gorevOnerileri.contains { $0.secili && $0.proje != nil })
            }
        }
        .onAppear {
            projeler = YeniTerminalMenusu.projeAdlari().filter { $0 != Paths.arastirmaAdi }
            secilen = Set(gece.ayar.sonProjeler.filter(projeler.contains))
            sabah = gece.varsayilanSabah()
        }
    }
}

// MARK: - Çalışırken

private struct CalismaDurumu: View {
    @ObservedObject private var gece = GeceAjani.shared
    let c: GeceCalismasi
    @State private var durdurSor = false

    var body: some View {
        PanoKutu(baslik: c.gorev == nil ? "Serbest araştırma sürüyor" : "Görev üzerinde çalışıyor", ikon: "moon.zzz") {
            HStack(alignment: .firstTextBaseline) {
                Text(c.durum.rawValue.capitalized(with: Locale(identifier: "tr_TR"))).font(.title3.weight(.semibold))
                if let n = c.not { Text(n).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                Button("Durdur", role: .destructive) { durdurSor = true }
            }
            if let g = c.gorev { Text("Görev: \(g)").font(.callout).lineLimit(3) }
            Text("Projeler: \(c.projeler.joined(separator: ", ")) · sabah \(Tarih.saat.string(from: c.sabah))")
                .font(.caption).foregroundStyle(.secondary)
            let sinir = c.oturumSiniri ?? 0.5
            ProgressView(value: min(c.buOturumda, sinir), total: sinir) {
                Text(c.oturumMetni ?? "Oturum kullanımı ölçülüyor…").font(.caption).monospacedDigit()
            }
            Text("Gecenin toplamı: \(c.kullanimMetni)\(c.kullanimHafta.map { " · haftalık \(oturumYuzdesi($0))" } ?? "") · \(c.token.formatted()) token")
                .font(.caption).monospacedDigit()
                .foregroundStyle((c.kullanimHafta ?? 0) >= GeceAjani.haftalikSinir ? .orange : .secondary)
        }
        .confirmationDialog("Gece Ajanı durdurulsun mu?", isPresented: $durdurSor) {
            Button("Durdur ve rapor yaz", role: .destructive) { gece.durdur() }
        } message: { Text("Çalışan işçiler sonlandırılır; bitmiş işlerden hemen rapor yazılır.") }
    }
}

private struct IsListesi: View {
    let c: GeceCalismasi
    @State private var acik = false

    var body: some View {
        DisclosureGroup(isExpanded: Binding(get: { acik || c.aktif }, set: { acik = $0 })) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(c.isler) { is_ in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: is_.rol.ikon).frame(width: 18).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(is_.baslik).font(.callout.weight(.medium))
                                Text("\(is_.rol.ad) · \(is_.proje)").font(.caption).foregroundStyle(.secondary)
                            }
                            if let o = is_.ozet { Text(o).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                            if let h = is_.hata { Text(h).font(.caption).foregroundStyle(.orange).lineLimit(2) }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            durumEtiketi(is_)
                            if let pay = c.oturumPayi(is_.maliyet), is_.maliyet > 0 {
                                Text("≈\(oturumYuzdesi(pay)) oturum").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                    .textSelection(.enabled)
                }
            }
            .padding(.top, 6)
        } label: {
            Label("İşler (\(c.isler.filter { $0.durum == .bitti }.count)/\(c.isler.count)) · \(c.kullanimMetni)",
                  systemImage: "person.3")
                .font(.headline)
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private func durumEtiketi(_ i: GeceIsi) -> some View {
        switch i.durum {
        case .calisiyor:
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                if let b = i.baslangic { Text(b, style: .timer).font(.caption).monospacedDigit() }
            }
        case .bitti: Label("bitti", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.green)
        case .basarisiz: Label("başarısız", systemImage: "xmark.circle").font(.caption).foregroundStyle(.red)
        case .atlandi: Label("atlandı", systemImage: "forward").font(.caption).foregroundStyle(.secondary)
        case .sirada: Label("sırada", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Rapor

private struct RaporGorunumu: View {
    let c: GeceCalismasi
    let rapor: GeceRaporu

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if c.arsivlendi == nil {
                PanoKutu(baslik: "Sabah raporu", ikon: "sun.horizon") {
                    Text(rapor.ozet).font(.title3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(GeceView.ad(c.id)) · \(c.isler.filter { $0.durum == .bitti }.count) iş · \(c.kullanimMetni)\(c.not.map { " · \($0)" } ?? "")")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if !c.aktif { ArsivleDugmesi(c: c) }
                    }
                }
            }
            ForEach(GeceOnerisi.Tur.allCases, id: \.self) { t in
                let l = rapor.oneriler.filter { $0.tur == t }
                if !l.isEmpty {
                    Text(t.ad).font(.headline).padding(.top, 4)
                    ForEach(l) { o in OneriKarti(gece: c.id, o: o) }
                }
            }
        }
    }
}

private struct OneriKarti: View {
    @ObservedObject private var ajan = GeceAjani.shared
    let gece: String
    let o: GeceOnerisi
    @State private var yamaGoster = false
    @State private var uygulaSor = false
    @State private var uygulaniyor = false
    @State private var hata: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                onemEtiketi
                Text(o.baslik).font(.callout.weight(.semibold))
                Spacer()
                Text(o.proje).font(.caption).foregroundStyle(.secondary)
            }
            Text(o.aciklama).font(.callout).fixedSize(horizontal: false, vertical: true)
            if let k = o.kanit {
                Text(k).font(.caption.monospaced()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let h = hata ?? o.kararNotu { Label(h, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
            HStack(spacing: 8) {
                if let k = o.karar {
                    Label(k.rawValue.capitalized(with: Locale(identifier: "tr_TR")),
                          systemImage: k == .uygulandi ? "checkmark.circle.fill" : "xmark.circle")
                        .font(.caption.weight(.semibold)).foregroundStyle(k == .uygulandi ? .green : .secondary)
                } else {
                    if o.isId != nil {
                        Button { yamaGoster = true } label: { Label("Yamayı gör", systemImage: "doc.text.magnifyingglass") }
                        Button { uygulaSor = true } label: {
                            Label(uygulaniyor ? "Uygulanıyor…" : "Uygula", systemImage: "checkmark")
                        }
                        .buttonStyle(.borderedProminent).disabled(uygulaniyor)
                    }
                    Button { ajan.konus(o.id, gece: gece) } label: { Label("Konuş", systemImage: "bubble.left") }
                    Button { ajan.reddet(o.id, gece: gece) } label: { Label("Reddet", systemImage: "xmark") }
                        .help("Bir daha önerilmez")
                }
                Spacer()
            }
            .controlSize(.small)
        }
        .textSelection(.enabled)
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .sheet(isPresented: $yamaGoster) { YamaSayfasi(baslik: o.baslik, metin: o.isId.map { ajan.yama($0, gece: gece) } ?? "") }
        .confirmationDialog("Yama \(o.proje) projesine uygulansın mı?", isPresented: $uygulaSor) {
            Button("Uygula") {
                uygulaniyor = true
                Task {
                    hata = await ajan.uygula(o.id, gece: gece)
                    uygulaniyor = false
                }
            }
        } message: { Text("Değişiklikler gerçek projedeki dosyalara yazılır (commit edilmez). Git ile geri alabilirsin.") }
    }

    private var onemEtiketi: some View {
        let renk: Color = switch o.onem { case "yüksek": .red; case "düşük": .secondary; default: .orange }
        return Text(o.onem).font(.caption2.weight(.semibold)).foregroundStyle(renk)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .overlay(Capsule().stroke(renk.opacity(0.5)))
    }
}

private struct YamaSayfasi: View {
    @Environment(\.dismiss) private var kapat
    let baslik: String
    let metin: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(baslik).font(.headline)
                Spacer()
                Button("Kapat") { kapat() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(metin.split(separator: "\n", omittingEmptySubsequences: false).prefix(4000).enumerated()), id: \.offset) { _, s in
                        Text(s.isEmpty ? " " : String(s))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(s.hasPrefix("+") && !s.hasPrefix("+++") ? .green
                                             : s.hasPrefix("-") && !s.hasPrefix("---") ? .red
                                             : s.hasPrefix("@@") ? .blue : .primary)
                            .fixedSize()
                    }
                }
                .padding(12)
                .textSelection(.enabled)
            }
        }
        .frame(minWidth: 700, minHeight: 500)
    }
}

// MARK: - Günlük

/// Gecenin adım adım günlüğü: yöneticinin kararları ve işçilerin her araç kullanımı, tek cümle
private struct GunlukGorunumu: View {
    @ObservedObject private var gece = GeceAjani.shared
    let c: GeceCalismasi
    @State private var acik = false
    /// "" = tümü, "yonetici" = yalnız yönetici, aksi hâlde iş kimliği
    @State private var suzgec = ""

    private var satirlar: [GeceOlayi] {
        let l = gece.olaylar
        switch suzgec {
        case "": return l
        case "yonetici": return l.filter { $0.isId == nil }
        default: return l.filter { $0.isId == suzgec }
        }
    }

    var body: some View {
        DisclosureGroup(isExpanded: $acik) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker("Göster", selection: $suzgec) {
                        Text("Tümü").tag("")
                        Text("Yönetici").tag("yonetici")
                        Text("Planlayıcı").tag("plan")
                        ForEach(c.isler) { Text("\($0.id) · \($0.baslik)").lineLimit(1).tag($0.id) }
                    }
                    .frame(maxWidth: 420)
                    Spacer()
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([GeceAjani.gunlukDosyasi(c.id)])
                    } label: { Label("Dosyayı göster", systemImage: "folder") }
                    .controlSize(.small)
                }
                ScrollViewReader { kaydir in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(satirlar.suffix(3000)) { o in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(o.zaman, format: .dateTime.hour().minute().second())
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    Text(etiket(o.isId))
                                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                        .frame(width: 90, alignment: .leading).lineLimit(1)
                                    Text(o.metin).font(.callout)
                                        .foregroundStyle(o.metin.hasPrefix("Son adım hata") || o.metin.hasPrefix("Başarısız") ? .orange : .primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .id(o.id)
                            }
                        }
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 380)
                    .onChange(of: gece.olaylar.count) { _, _ in
                        // Gece sürerken en yeni satıra in
                        if c.aktif, let son = satirlar.last { kaydir.scrollTo(son.id, anchor: .bottom) }
                    }
                    .onAppear { if let son = satirlar.last { kaydir.scrollTo(son.id, anchor: .bottom) } }
                }
            }
            .padding(.top, 6)
        } label: {
            Label("Günlük (\(gece.olaylar.count) adım)", systemImage: "list.bullet.rectangle").font(.headline)
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
        .onAppear { acik = c.aktif }
    }

    private func etiket(_ isId: String?) -> String {
        guard let isId else { return "Yönetici" }
        if isId == "plan" { return "Planlayıcı" }
        guard let i = c.isler.first(where: { $0.id == isId }) else { return isId }
        return "\(isId) \(i.rol.ad)"
    }
}

// MARK: - Arşiv

/// "Özetle ve Arşivle": gecenin kısa özeti hafızaya yazılır, gece arşive geçer, kopyalar silinir
private struct ArsivleDugmesi: View {
    @ObservedObject private var gece = GeceAjani.shared
    let c: GeceCalismasi
    @State private var sor = false
    @State private var hata: String?

    private var kararsiz: Int { c.rapor?.oneriler.filter { $0.karar == nil }.count ?? 0 }

    var body: some View {
        HStack(spacing: 8) {
            if let hata { Text(hata).font(.caption).foregroundStyle(.red) }
            Button { sor = true } label: {
                if gece.arsivlenenler.contains(c.id) {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Özetleniyor…") }
                } else {
                    Label("Özetle ve Arşivle", systemImage: "archivebox")
                }
            }
            .disabled(gece.arsivlenenler.contains(c.id))
        }
        .confirmationDialog("Bu gece özetlenip arşivlensin mi?", isPresented: $sor) {
            Button("Özetle ve Arşivle") { Task { hata = await gece.arsivle(c.id) } }
        } message: {
            Text((kararsiz > 0 ? "Karar vermediğin \(kararsiz) madde reddedilmeden arşive geçer. " : "")
                 + "Proje kopyaları ve derleme çıktıları silinir; rapor, yamalar, özet ve günlük saklanır. Özet MacAsistan'ın hafızasına da yazılır.")
        }
    }
}

/// Arşivlenmiş gece: özet ve istenirse rapor
private struct ArsivKarti: View {
    let c: GeceCalismasi
    @State private var raporAcik = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PanoKutu(baslik: "Arşivlendi · \(GeceView.ad(c.id))", ikon: "archivebox") {
                Text(c.arsivOzeti ?? "").fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if let r = c.rapor {
                    let o = r.oneriler
                    Text("\(o.filter { $0.karar == .uygulandi }.count) uygulandı · \(o.filter { $0.karar == .reddedildi }.count) reddedildi · \(o.filter { $0.karar == nil }.count) karar verilmedi · \(c.kullanimMetni)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let r = c.rapor {
                DisclosureGroup("Raporu göster", isExpanded: $raporAcik) {
                    RaporGorunumu(c: c, rapor: r).padding(.top, 6)
                }
                .padding(.horizontal, 4)
            }
        }
    }
}

// MARK: - Sohbetten gelen öneriler

/// Sohbette "bunu gece ajanına verelim" denince düşen görev önerileri: işleme al ya da kaldır
private struct SohbetOnerileri: View {
    @ObservedObject private var gece = GeceAjani.shared
    @State private var calisan: UUID?
    @State private var notlar: [UUID: String] = [:]

    var body: some View {
        PanoKutu(baslik: "Sohbetten gelen öneriler", ikon: "bubble.left.and.text.bubble.right") {
            ForEach(gece.gorevOnerileri) { o in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(o.baslik).font(.callout.weight(.semibold))
                        Text(o.proje ?? "proje belirtilmedi").font(.caption).foregroundStyle(o.proje == nil ? .orange : .secondary)
                        Spacer()
                        Text(o.olusturma, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(o.metin).font(.callout).foregroundStyle(.secondary).lineLimit(4).textSelection(.enabled)
                    HStack(spacing: 8) {
                        if o.secili {
                            Label("Bu gece işlenecek", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.indigo)
                            Button("Vazgeç") { gece.oneriVazgec(o.id) }
                        } else {
                            Button {
                                calisan = o.id
                                Task {
                                    let sonuc = await gece.oneriIsle(o.id)
                                    if case .geceyeEklendi = sonuc {} else { notlar[o.id] = sonuc.metin }
                                    calisan = nil
                                }
                            } label: {
                                Label(calisan == o.id ? "Ekleniyor…" : (gece.calisma?.aktif == true ? "İşleme al (bu geceye ekle)" : "İşleme al"),
                                      systemImage: "moon.zzz")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(calisan != nil)
                        }
                        Button(role: .destructive) { gece.oneriKaldir(o.id) } label: { Label("Kaldır", systemImage: "trash") }
                        if let n = notlar[o.id] { Text(n).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}
