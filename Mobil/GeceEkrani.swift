import SwiftUI

/// Şimdi ekranındaki Gece Ajanı kartı: çalışıyorsa durum, rapor varsa özet; dokununca Gece ekranı
struct GeceKarti: View {
    @EnvironmentObject var baglanti: Baglanti

    var body: some View {
        let g = baglanti.veri?.gece
        Button { baglanti.geceAcilsin = true } label: {
            Kutu(baslik: "Gece Ajanı", ikon: "moon.stars") {
                HStack(alignment: .firstTextBaseline) {
                    if let g, g.aktif {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Çalışıyor · \(g.isler.filter { $0.durum == .bitti }.count)/\(g.isler.count) iş").font(.callout.weight(.semibold))
                            Text(g.not ?? g.durum.rawValue).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    } else if let g, let r = g.rapor, g.arsivlendi == nil, g.baslangic > .now.addingTimeInterval(-36 * 3600) {
                        let bekleyen = r.oneriler.filter { $0.karar == nil }.count
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bekleyen > 0 ? "Rapor hazır · \(bekleyen) madde bekliyor" : "Rapor okundu").font(.callout.weight(.semibold))
                            Text(r.ozet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    } else {
                        let bekleyen = baglanti.veri?.geceOnerileri?.count ?? 0
                        Text(bekleyen > 0 ? "Sohbetten \(bekleyen) öneri bekliyor" : "Bu gece çalıştır").font(.callout)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

/// Gece Ajanı: başlat, durum, sabah raporu ve kararlar
struct GeceEkrani: View {
    @EnvironmentObject var baglanti: Baglanti
    @State private var baslatAcik = false
    @State private var durdurSor = false
    @State private var arsivSor = false
    @State private var arsivleniyor = false

    private var g: GeceCalismasi? { baglanti.veri?.gece }

    var body: some View {
        List {
            if let oneriler = baglanti.veri?.geceOnerileri, !oneriler.isEmpty {
                Section {
                    ForEach(oneriler) { o in SohbetOnerisiSatiri(o: o, geceAktif: g?.aktif == true) }
                } header: { Text("Sohbetten gelen öneriler") } footer: {
                    Text(g?.aktif == true ? "İşleme al, öneriyi çalışan geceye ekler." : "İşleme al, öneriyi bu gece başlatıldığında göreve katar.")
                }
            }
            if let g {
                if g.aktif {
                    Section("Çalışıyor") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(g.not ?? g.durum.rawValue).font(.callout)
                            if let gorev = g.gorev { Text("Görev: \(gorev)").font(.caption).lineLimit(3) }
                            ProgressView(value: min(g.buOturumda, g.oturumSiniri ?? 0.5), total: g.oturumSiniri ?? 0.5) {
                                Text("\(g.oturumMetni ?? "Oturum kullanımı ölçülüyor…") · sabah \(g.sabah.formatted(date: .omitted, time: .shortened))")
                                    .font(.caption).monospacedDigit()
                            }
                        }
                        Button("Durdur ve rapor yaz", role: .destructive) { durdurSor = true }
                    }
                }
                if g.arsivlendi != nil {
                    Section("Arşivlendi") {
                        Text(g.arsivOzeti ?? "")
                        if let o = g.rapor?.oneriler {
                            Text("\(o.filter { $0.karar == .uygulandi }.count) uygulandı · \(o.filter { $0.karar == .reddedildi }.count) reddedildi · \(o.filter { $0.karar == nil }.count) karar verilmedi")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let r = g.rapor {
                    Section(g.arsivlendi == nil ? "Sabah raporu" : "Arşivlenen rapor") {
                        Text(r.ozet)
                        Text("\(g.isler.filter { $0.durum == .bitti }.count) iş · \(g.kullanimMetni)\(g.not.map { " · \($0)" } ?? "")")
                            .font(.caption).foregroundStyle(.secondary)
                        if g.arsivlendi == nil && !g.aktif {
                            Button { arsivSor = true } label: {
                                if arsivleniyor {
                                    HStack { ProgressView(); Text("Özetleniyor…") }
                                } else {
                                    Label("Özetle ve Arşivle", systemImage: "archivebox")
                                }
                            }
                            .disabled(arsivleniyor)
                        }
                    }
                    ForEach(GeceOnerisi.Tur.allCases, id: \.self) { t in
                        let l = r.oneriler.filter { $0.tur == t }
                        if !l.isEmpty {
                            Section(t.ad) {
                                ForEach(l) { o in
                                    NavigationLink { OneriDetay(gece: g.id, oneriId: o.id) } label: { OneriSatiri(o: o) }
                                }
                            }
                        }
                    }
                }
                Section {
                    NavigationLink { GeceGunlukEkrani(gece: g) } label: {
                        Label("Günlük: adım adım ne yapıldı", systemImage: "list.bullet.rectangle")
                    }
                    Text("Gecenin toplamı: \(g.kullanimMetni)\(g.kullanimHafta.map { " · haftalık \(oturumYuzdesi($0))" } ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !g.isler.isEmpty {
                    Section("İşler") {
                        ForEach(g.isler) { i in
                            HStack(alignment: .top) {
                                Image(systemName: i.rol.ikon).foregroundStyle(.secondary).frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(i.baslik).font(.callout)
                                    Text("\(i.rol.ad) · \(i.proje)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(i.durum.rawValue).font(.caption)
                                    .foregroundStyle(i.durum == .bitti ? .green : i.durum == .basarisiz ? .red : .secondary)
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if g == nil && (baglanti.veri?.geceOnerileri ?? []).isEmpty {
                ContentUnavailableView("Henüz gece çalışmadı", systemImage: "moon.stars",
                                       description: Text("Sağ üstteki + ile seçtiğin projelerde bu gece çalıştırabilirsin. Gerçek projelerine dokunmaz; sabah rapor ve yamalar bırakır."))
            }
        }
        .navigationTitle("Gece Ajanı")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { baslatAcik = true } label: { Image(systemName: "plus") }
                    .disabled(g?.aktif == true || baglanti.durum != .bagli)
            }
        }
        .sheet(isPresented: $baslatAcik) { GeceBaslat() }
        .confirmationDialog("Bu gece özetlenip arşivlensin mi?", isPresented: $arsivSor, titleVisibility: .visible) {
            Button("Özetle ve Arşivle") {
                guard let id = g?.id else { return }
                arsivleniyor = true
                Task {
                    _ = await baglanti.calistir(UzakIstek(tip: .geceArsivle, gece: id))
                    arsivleniyor = false
                }
            }
        } message: {
            let k = g?.rapor?.oneriler.filter { $0.karar == nil }.count ?? 0
            Text((k > 0 ? "Karar vermediğin \(k) madde reddedilmeden arşive geçer. " : "") + "Mac'teki proje kopyaları silinir; rapor, yamalar ve günlük saklanır.")
        }
        .confirmationDialog("Gece Ajanı durdurulsun mu?", isPresented: $durdurSor, titleVisibility: .visible) {
            Button("Durdur", role: .destructive) { baglanti.yap(UzakIstek(tip: .geceDurdur), tekrarla: false) }
        } message: { Text("Çalışan işçiler sonlandırılır; bitmiş işlerden rapor yazılır.") }
        .mobilCerceve()
    }
}

private struct OneriSatiri: View {
    let o: GeceOnerisi
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(o.baslik).font(.callout.weight(.semibold)).lineLimit(2)
                Spacer()
                if let k = o.karar {
                    Image(systemName: k == .uygulandi ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(k == .uygulandi ? .green : .secondary)
                } else if o.isId != nil {
                    Image(systemName: "doc.badge.plus").foregroundStyle(.tint)
                }
            }
            Text("\(o.proje) · \(o.onem)").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct OneriDetay: View {
    @EnvironmentObject var baglanti: Baglanti
    @Environment(\.dismiss) private var kapat
    let gece: String
    let oneriId: String
    @State private var yama: String?
    @State private var uygulaSor = false
    @State private var calisiyor = false

    private var o: GeceOnerisi? { baglanti.veri?.gece?.rapor?.oneriler.first { $0.id == oneriId } }

    var body: some View {
        ScrollView {
            if let o {
                VStack(alignment: .leading, spacing: 12) {
                    Text(o.baslik).font(.title3.weight(.semibold))
                    Text("\(o.tur.ad) · \(o.proje) · \(o.onem)").font(.caption).foregroundStyle(.secondary)
                    Text(o.aciklama)
                    if let k = o.kanit {
                        Text(k).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    if let n = o.kararNotu { Label(n, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                    if let k = o.karar {
                        Label(k.rawValue, systemImage: k == .uygulandi ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundStyle(k == .uygulandi ? .green : .secondary)
                    } else {
                        VStack(spacing: 8) {
                            if o.isId != nil {
                                Button { uygulaSor = true } label: {
                                    Label(calisiyor ? "Uygulanıyor…" : "Mac'te uygula", systemImage: "checkmark").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent).disabled(calisiyor)
                            }
                            HStack {
                                Button { karar("konus"); baglanti.sekmeIstegi = .sohbet } label: {
                                    Label("Konuş", systemImage: "bubble.left").frame(maxWidth: .infinity)
                                }
                                Button { karar("reddet") } label: { Label("Reddet", systemImage: "xmark").frame(maxWidth: .infinity) }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    if o.isId != nil {
                        if let yama {
                            ScrollView(.horizontal) {
                                Text(yama.isEmpty ? "Yama boş" : yama)
                                    .font(.system(size: 10, design: .monospaced))
                                    .fixedSize()
                                    .textSelection(.enabled)
                                    .padding(8)
                            }
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                        } else {
                            Button("Yamayı göster") {
                                Task { yama = await baglanti.calistir(UzakIstek(tip: .geceYama, gece: gece, oneriId: oneriId))?.metin ?? "" }
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Yama Mac'teki \(o?.proje ?? "") projesine uygulansın mı?", isPresented: $uygulaSor, titleVisibility: .visible) {
            Button("Uygula") {
                calisiyor = true
                Task {
                    _ = await baglanti.calistir(UzakIstek(tip: .geceKarar, islem: "uygula", gece: gece, oneriId: oneriId))
                    calisiyor = false
                }
            }
        } message: { Text("Dosyalar değişir, commit edilmez. Git ile geri alınabilir.") }
    }

    private func karar(_ islem: String) {
        baglanti.yap(UzakIstek(tip: .geceKarar, islem: islem, gece: gece, oneriId: oneriId), tekrarla: false)
    }
}

/// Telefondan yeni gece başlatma
private struct GeceBaslat: View {
    @EnvironmentObject var baglanti: Baglanti
    @Environment(\.dismiss) private var kapat
    @State private var projeler: [String] = []
    @State private var secilen: Set<String> = []
    @State private var gorev = ""
    @State private var sabah = GeceBaslat.yarinSabah()
    @State private var calisiyor = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Boş bırakırsan serbest araştırma yapar", text: $gorev, axis: .vertical).lineLimit(2...6)
                } header: { Text("Görev (isteğe bağlı)") }
                Section("Projeler") {
                    ForEach(projeler, id: \.self) { p in
                        Button {
                            if secilen.contains(p) { secilen.remove(p) } else { secilen.insert(p) }
                        } label: {
                            HStack {
                                Text(p).foregroundStyle(.primary)
                                Spacer()
                                if secilen.contains(p) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                    }
                }
                if let isaretli = baglanti.veri?.geceOnerileri?.filter(\.secili), !isaretli.isEmpty {
                    Section("Sohbetten eklenecek görevler") {
                        ForEach(isaretli) { o in
                            Label("\(o.baslik) · \(o.proje ?? "proje belirtilmedi")", systemImage: "checkmark.circle.fill")
                                .font(.callout).foregroundStyle(.indigo)
                        }
                    }
                }
                Section {
                    DatePicker("Sabah", selection: $sabah)
                } footer: {
                    Text("Mac şarjda ve kapağı açık kalmalı. Oturum sınırı Mac'teki Gece ayarından gelir.")
                }
            }
            .navigationTitle("Bu geceyi başlat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { kapat() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Başlat") {
                        calisiyor = true
                        Task {
                            let y = await baglanti.calistir(UzakIstek(tip: .geceBaslat, metin: gorev,
                                                                       projeler: projeler.filter(secilen.contains), zaman: sabah))
                            calisiyor = false
                            if y != nil { kapat() }
                        }
                    }
                    .disabled((secilen.isEmpty && !isaretliVar) || calisiyor)
                }
            }
            .task {
                // Araştırma arşivi bir kod projesi değil; araştırmalar sohbetten öneri olarak gelir
                if let y = await baglanti.sor(UzakIstek(tip: .projeler)), let l = y.liste { projeler = l.filter { $0 != "AraştırmaAlanı" } }
            }
        }
    }

    private var isaretliVar: Bool { baglanti.veri?.geceOnerileri?.contains { $0.secili && $0.proje != nil } == true }

    static func yarinSabah() -> Date {
        let tk = Calendar.current
        var b = tk.dateComponents([.year, .month, .day], from: .now)
        b.hour = 7; b.minute = 30
        let d = tk.date(from: b) ?? .now
        return d > .now.addingTimeInterval(3600) ? d : tk.date(byAdding: .day, value: 1, to: d) ?? d
    }
}

/// Gecenin adım adım günlüğü (Mac'ten istenir; gece sürerken 5 sn'de bir yenilenir)
private struct GeceGunlukEkrani: View {
    @EnvironmentObject var baglanti: Baglanti
    let gece: GeceCalismasi
    @State private var olaylar: [GeceOlayi] = []
    @State private var suzgec = ""

    private var satirlar: [GeceOlayi] {
        suzgec.isEmpty ? olaylar : olaylar.filter { ($0.isId ?? "yonetici") == suzgec }
    }

    var body: some View {
        ScrollViewReader { kaydir in
            List(satirlar) { o in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(o.zaman, format: .dateTime.hour().minute().second()).monospacedDigit()
                        Text(etiket(o.isId)).fontWeight(.semibold)
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                    Text(o.metin).font(.footnote)
                        .foregroundStyle(o.metin.hasPrefix("Son adım hata") || o.metin.hasPrefix("Başarısız") ? .orange : .primary)
                }
                .id(o.id)
            }
            .listStyle(.plain)
            .onChange(of: olaylar.count) { _, _ in
                if let son = satirlar.last { kaydir.scrollTo(son.id, anchor: .bottom) }
            }
        }
        .overlay { if olaylar.isEmpty { ProgressView() } }
        .navigationTitle("Günlük")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Göster", selection: $suzgec) {
                        Text("Tümü").tag("")
                        Text("Yönetici").tag("yonetici")
                        Text("Planlayıcı").tag("plan")
                        ForEach(gece.isler) { Text("\($0.id) · \($0.baslik)").tag($0.id) }
                    }
                } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
            }
        }
        .task(id: baglanti.durum == .bagli) {
            while !Task.isCancelled {
                if let y = await baglanti.sor(UzakIstek(tip: .geceGunlugu, gece: gece.id)), let l = y.geceOlaylari { olaylar = l }
                guard baglanti.veri?.gece?.id == gece.id, baglanti.veri?.gece?.aktif == true else { break }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func etiket(_ isId: String?) -> String {
        guard let isId else { return "Yönetici" }
        if isId == "plan" { return "Planlayıcı" }
        guard let i = gece.isler.first(where: { $0.id == isId }) else { return isId }
        return "\(isId) \(i.rol.ad)"
    }
}

/// Sohbetten gelen tek öneri: İşleme al / Vazgeç / Kaldır
private struct SohbetOnerisiSatiri: View {
    @EnvironmentObject var baglanti: Baglanti
    let o: GeceGorevOnerisi
    let geceAktif: Bool
    @State private var calisiyor = false
    @State private var not: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(o.baslik).font(.callout.weight(.semibold))
                Spacer()
                Text(o.proje ?? "proje yok").font(.caption).foregroundStyle(o.proje == nil ? .orange : .secondary)
            }
            Text(o.metin).font(.caption).foregroundStyle(.secondary).lineLimit(4)
            HStack {
                if o.secili {
                    Label("Bu gece işlenecek", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.indigo)
                    Spacer()
                    Button("Vazgeç") { islem("vazgec") }.buttonStyle(.bordered)
                } else {
                    Button {
                        calisiyor = true
                        Task {
                            let y = await baglanti.calistir(UzakIstek(tip: .geceOneri, islem: "isle", oneriId: o.id.uuidString))
                            not = y?.metin
                            calisiyor = false
                        }
                    } label: { Label(calisiyor ? "Ekleniyor…" : "İşleme al", systemImage: "moon.zzz") }
                    .buttonStyle(.borderedProminent).disabled(calisiyor)
                    Spacer()
                }
                Button(role: .destructive) { islem("kaldir") } label: { Image(systemName: "trash") }.buttonStyle(.bordered)
            }
            .font(.caption)
            if let not { Text(not).font(.caption2).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 4)
    }

    private func islem(_ ad: String) {
        baglanti.yap(UzakIstek(tip: .geceOneri, islem: ad, oneriId: o.id.uuidString), tekrarla: false)
    }
}
