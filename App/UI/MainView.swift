import SwiftUI

struct MainView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var terminal = TerminalYonetici.shared

    var body: some View {
        NavigationSplitView {
            List(Sekme.allCases, selection: Binding(get: { state.sekme }, set: { if let s = $0 { state.sekme = s } })) { s in
                Label {
                    HStack {
                        Text(s.rawValue)
                        Spacer()
                        if s == .kartlar, !state.bekleyenKartlar.isEmpty {
                            Text("\(state.bekleyenKartlar.count)").font(.caption.bold())
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(.orange.opacity(0.25), in: Capsule())
                        }
                        if s == .terminal, terminal.acikSayisi > 0 {
                            Text("\(terminal.acikSayisi)").font(.caption.bold())
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background((terminal.calisanSayisi > 0 ? SwiftUI.Color.orange : .secondary).opacity(0.25), in: Capsule())
                                .help("\(terminal.acikSayisi) terminal açık")
                        }
                        if s == .gorevler, !state.acikGorevler.isEmpty {
                            Text("\(state.acikGorevler.count)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } icon: { Image(systemName: s.ikon) }
                .tag(s)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
        } detail: {
            switch state.sekme {
            case .simdi: SimdiView()
            case .kartlar: KartlarView()
            case .sohbet: SohbetView()
            case .terminal: TerminalSekmesi().environmentObject(terminal)
            case .gorevler: GorevlerView()
            case .ben: BenView()
            }
        }
    }
}

// MARK: - Şimdi

struct SimdiView: View {
    @EnvironmentObject var state: AppState
    @State private var olaylar: [Olay] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !state.erisimIzni || !state.hookKurulu {
                    KurulumUyari()
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(state.simdiMetni).font(.title2.weight(.semibold))
                        if let not = state.durumNotu { Text(not).foregroundStyle(.secondary) }
                        HStack(spacing: 12) {
                            if let d = state.sonDusunme {
                                Text("Son düşünme: \(Tarih.saat.string(from: d))").font(.caption).foregroundStyle(.secondary)
                            }
                            Button(state.dusunuyor ? "Düşünüyor…" : "Şimdi düşün") { Task { await state.dusun() } }
                                .disabled(state.dusunuyor).controlSize(.small)
                        }
                        if let h = state.sonHata { Text(h).font(.caption).foregroundStyle(.red) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } label: { Text("Şu an") }

                HStack {
                    Button {
                        Task { await state.gunBrifingi() }
                    } label: { Label(state.brifingHazirlaniyor ? "Hazırlanıyor…" : "Günün brifingi", systemImage: "sun.horizon") }
                    .disabled(state.brifingHazirlaniyor)
                    if let p = state.simdi?.proje {
                        Button {
                            state.projeDonusKontrol(p, zorla: true)
                        } label: { Label("\(p): nerede kalmıştım?", systemImage: "arrow.uturn.backward.circle") }
                    }
                }

                BekciKutusu()

                if !state.bugunProjeler.isEmpty {
                    GroupBox("Bugün") {
                        let enCok = max(state.bugunProjeler.first?.1 ?? 1, 1)
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(state.bugunProjeler.prefix(8), id: \.0) { p in
                                HStack {
                                    Text(p.0).frame(width: 140, alignment: .leading).lineLimit(1)
                                    GeometryReader { g in
                                        Capsule().fill(.tint.opacity(0.5))
                                            .frame(width: max(4, g.size.width * CGFloat(p.1) / CGFloat(enCok)))
                                    }.frame(height: 8)
                                    Text(p.1 >= 60 ? "\(p.1 / 60) sa \(p.1 % 60) dk" : "\(p.1) dk")
                                        .font(.caption).foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
                                }
                            }
                        }.padding(.vertical, 4)
                    }
                }

                GroupBox("Son 3 saat") {
                    if olaylar.isEmpty {
                        Text("Henüz olay yok. Çalıştıkça burada görünecek.").foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(Brain.olayOzeti(olaylar))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(20)
        }
        .onAppear { olaylar = state.sonOlaylar() }
        .onReceive(Timer.publish(every: 15, on: .main, in: .common).autoconnect()) { _ in olaylar = state.sonOlaylar() }
    }
}

struct KurulumUyari: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if !state.erisimIzni {
                    HStack {
                        Label("Pencere başlıklarını okumak için Erişilebilirlik izni gerekli.", systemImage: "exclamationmark.triangle")
                        Spacer()
                        Button("İzin ver") { state.erisimIzniIste() }
                    }
                }
                if !state.hookKurulu {
                    Label("Claude Code hook'ları kurulu değil: scripts/install-hooks.sh", systemImage: "exclamationmark.triangle")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        } label: { Text("Kurulum") }
    }
}

// MARK: - Kartlar

struct KartlarView: View {
    @EnvironmentObject var state: AppState
    @State private var gecmisiGoster = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if state.bekleyenKartlar.isEmpty {
                    ContentUnavailableView("Şimdilik soru yok", systemImage: "checkmark.bubble",
                                           description: Text("Asistan bir şey merak ettiğinde ya da önerisi olduğunda burada görünecek."))
                        .padding(.top, 40)
                }
                ForEach(state.bekleyenKartlar.reversed()) { k in KartView(kart: k) }

                if !state.ertelenenKartlar.isEmpty {
                    DisclosureGroup("Ertelenenler (\(state.ertelenenKartlar.count))") {
                        ForEach(state.ertelenenKartlar) { k in
                            HStack {
                                Image(systemName: "clock").foregroundStyle(.secondary)
                                VStack(alignment: .leading) {
                                    Text(k.baslik)
                                    if let b = k.erteleBitis {
                                        Text("\(b.formatted(.dateTime.weekday(.wide).hour().minute().locale(Locale(identifier: "tr_TR")))) geri gelecek")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button("Şimdi göster") { state.ertelemeyiKaldir(k) }.controlSize(.small)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                let gecmis = state.kartlar.filter { $0.durum != .bekliyor }
                if !gecmis.isEmpty {
                    DisclosureGroup("Geçmiş (\(gecmis.count))", isExpanded: $gecmisiGoster) {
                        ForEach(gecmis.suffix(50).reversed()) { k in
                            HStack(alignment: .top) {
                                Image(systemName: k.durum == .reddedildi ? "xmark.circle"
                                      : k.durum == .kendiOnerisi ? "person.crop.circle.badge.checkmark"
                                      : k.durum == .yapildi ? "checkmark.seal" : "checkmark.circle")
                                    .foregroundStyle(k.durum == .reddedildi ? Color.secondary
                                                     : k.durum == .kendiOnerisi ? Color.teal : Color.green)
                                VStack(alignment: .leading) {
                                    Text(k.baslik)
                                    if let c = k.cevap {
                                        Text(k.durum == .kendiOnerisi ? "Senin önerin: \(c)" : c)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    if let r = k.redNedeni { Text("Red nedeni: \(r)").font(.caption).foregroundStyle(.secondary) }
                                    if k.konusmaVar {
                                        Text("\(k.mesajlar?.count ?? 0) mesajlık konuşma").font(.caption2).foregroundStyle(.tertiary)
                                    }
                                }
                                Spacer()
                            }.padding(.vertical, 2)
                        }
                    }
                }
            }
            .padding(20)
        }
    }
}

struct KartView: View {
    @EnvironmentObject var state: AppState
    let kart: Kart
    @State private var mesaj = ""
    @State private var konusmaAcik = false
    @State private var duzenleniyor = false
    @State private var taslak: Kart?
    @State private var redSoruluyor = false
    @State private var redNedeni = ""
    @State private var kendiOneriAcik = false
    @State private var aksiyonAcik = false
    @State private var aksiyonIstek = ""
    @State private var kendiOneri = ""

    private var bekliyor: Bool { state.kartBekliyor.contains(kart.id) }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                ust
                if duzenleniyor, taslak != nil { duzenlemeAlani } else { icerik }
                if kart.konusmaVar || bekliyor { konusma }
                if kart.tur == .soru || konusmaAcik || kart.konusmaVar { yazmaAlani }
                if redSoruluyor { redAlani }
                else if kendiOneriAcik { kendiOneriAlani }
                else if aksiyonAcik { aksiyonAlani }
                else { butonlar }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Parçalar

    private var ust: some View {
        HStack {
            Label(etiket, systemImage: ikon).font(.caption.bold()).foregroundStyle(renk)
            if let p = kart.proje { Text(p).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Text(Tarih.saat.string(from: kart.olusturma)).font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var icerik: some View {
        Text(kart.baslik).font(.body.weight(.medium)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        if !kart.aciklama.isEmpty {
            if kart.tur == .bilgi {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(kart.aciklama.split(separator: "\n").enumerated()), id: \.offset) { _, satir in
                        Text(LocalizedStringKey(String(satir))).font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .textSelection(.enabled)
            } else {
                Text(kart.aciklama).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if let istek = kart.claudeIstek {
            Text("Claude Code'a: “\(istek)”").font(.caption).padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                .textSelection(.enabled)
        }
        if kart.tur == .gorev, kart.gorevTarih != nil || kart.gorevSaat != nil {
            Label([kart.gorevTarih, kart.gorevSaat].compactMap { $0 }.joined(separator: " "), systemImage: "clock")
                .font(.caption)
        }
    }

    private var duzenlemeAlani: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Başlık", text: bag(\.baslik), axis: .vertical).textFieldStyle(.roundedBorder)
            if kart.tur == .oneri {
                TextField("Claude Code'a verilecek istek (boş = aksiyon yok)", text: Binding(
                    get: { taslak?.claudeIstek ?? "" }, set: { taslak?.claudeIstek = $0.isEmpty ? nil : $0 }),
                          axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...6)
                TextField("Proje", text: Binding(get: { taslak?.proje ?? "" }, set: { taslak?.proje = $0.isEmpty ? nil : $0 }))
                    .textFieldStyle(.roundedBorder)
            }
            if kart.tur == .gorev {
                HStack {
                    TextField("Tarih (yyyy-MM-dd)", text: Binding(get: { taslak?.gorevTarih ?? "" },
                                                                 set: { taslak?.gorevTarih = $0.isEmpty ? nil : $0 }))
                    TextField("Saat (HH:mm)", text: Binding(get: { taslak?.gorevSaat ?? "" },
                                                           set: { taslak?.gorevSaat = $0.isEmpty ? nil : $0 }))
                }.textFieldStyle(.roundedBorder)
            }
            HStack {
                Button("Kaydet") {
                    if let t = taslak { state.kartGuncelle(t) }
                    duzenleniyor = false
                }.buttonStyle(.borderedProminent)
                Button("Vazgeç") { duzenleniyor = false }
            }
        }
    }

    private var konusma: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(kart.mesajlar ?? []) { m in
                HStack(alignment: .top) {
                    if m.rol == .sen { Spacer(minLength: 40) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(LocalizedStringKey(m.metin))
                            .font(.callout)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(m.aksiyonlar ?? []) { a in
                            AksiyonKutusu(aksiyon: a) { a in state.aksiyonBaslat(a, mesaj: m.id, kart: kart.id) }
                        }
                    }
                        .padding(8)
                        .background(m.rol == .sen ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 10))
                    if m.rol == .asistan { Spacer(minLength: 40) }
                }
            }
            if bekliyor {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Düşünüyor…").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(.top, 2)
    }

    private var yazmaAlani: some View {
        HStack(alignment: .bottom) {
            TextField(kart.tur == .soru ? "Cevabın ya da sorun…" : "Bu konuda ne düşünüyorsun?", text: $mesaj, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...5)
                .onSubmit(gonder)
            MikrofonButonu(metin: $mesaj).padding(.bottom, 4)
            Button(action: gonder) { Image(systemName: "paperplane.fill") }
                .disabled(bekliyor || mesaj.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private var redAlani: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Neden? (isteğe bağlı — asistan bundan öğrenir)", text: $redNedeni, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { state.reddet(kart, neden: redNedeni) }
                MikrofonButonu(metin: $redNedeni)
            }
            HStack {
                Button("Reddet") { state.reddet(kart, neden: redNedeni) }.buttonStyle(.borderedProminent).tint(.red)
                Button("Vazgeç") { redSoruluyor = false; redNedeni = "" }
            }
        }
    }

    private var aksiyonAlani: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Claude Code'a verilecek istek\(kart.proje.map { " · \($0)" } ?? "")", systemImage: "terminal")
                .font(.caption.bold()).foregroundStyle(.orange)
            TextField("Claude Code ne yapsın?", text: $aksiyonIstek, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...8)
                .overlay(alignment: .topTrailing) { MikrofonButonu(metin: $aksiyonIstek).padding(5) }
            HStack {
                Button { state.kartAksiyonu(kart, istek: aksiyonIstek) } label: {
                    Label("Claude Code'da başlat", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent).tint(.orange)
                .disabled(aksiyonIstek.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Vazgeç") { aksiyonAcik = false }
            }
        }
    }

    private var aksiyonAlButonu: some View {
        Button {
            aksiyonIstek = state.kartAksiyonTaslagi(kart)
            aksiyonAcik = true
        } label: { Label("Aksiyon Al", systemImage: "play.fill") }
        .tint(.orange)
        .disabled(bekliyor)
        .help("Bu kart için Claude Code'u başlat (isteği başlatmadan önce düzenleyebilirsin)")
    }

    private var kendiOneriAlani: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(kart.kullaniciMesajlari.isEmpty
                      ? "Senin önerin ne?"
                      : "Önerin (boş bırakırsan konuşmada yazdıkların kaydedilir)",
                      text: $kendiOneri, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...5)
                .overlay(alignment: .topTrailing) { MikrofonButonu(metin: $kendiOneri).padding(5) }
            HStack {
                Button("Kaydet ve kapat") { state.kendiOnerisiyleKapat(kart, metin: kendiOneri) }
                    .buttonStyle(.borderedProminent).tint(.teal)
                    .disabled(kendiOneri.trimmingCharacters(in: .whitespaces).isEmpty && kart.kullaniciMesajlari.isEmpty)
                Button("Vazgeç") { kendiOneriAcik = false; kendiOneri = "" }
            }
        }
    }

    private var erteleMenusu: some View {
        Menu {
            Button("1 saat") { state.ertele(kart, sure: 3600) }
            Button("Yarın sabah") { state.ertele(kart, sure: nil) }
            Button("3 gün") { state.ertele(kart, sure: 3 * 86400) }
            Button("1 hafta") { state.ertele(kart, sure: 7 * 86400) }
        } label: { Label("Ertele", systemImage: "clock.arrow.circlepath") }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(bekliyor)
    }

    private var yaptimButonu: some View {
        Button { state.yaptim(kart) } label: { Label("Yaptım", systemImage: "checkmark.seal") }
            .tint(.green)
            .disabled(bekliyor)
            .help("Bunu kendin hallettin; kart kapanır ve asistan not alır")
    }

    @ViewBuilder private var butonlar: some View {
        HStack {
            switch kart.tur {
            case .soru:
                Button("Tamamla") { state.soruyuTamamla(kart) }
                    .buttonStyle(.borderedProminent)
                    .disabled(kart.kullaniciMesajlari.isEmpty || bekliyor)
                    .help("Yazdıkların cevap olarak hafızaya kaydedilir")
                Button("Geç") { state.reddet(kart) }
                erteleMenusu
            case .bilgi:
                Button("Tamam") { state.onayla(kart) }.buttonStyle(.borderedProminent)
                aksiyonAlButonu
                erteleMenusu
                if !kart.konusmaVar && !konusmaAcik {
                    Button { konusmaAcik = true } label: { Label("Konuş", systemImage: "bubble.left.and.bubble.right") }
                }
            case .oneri, .gorev:
                Button(kart.tur == .gorev ? "Ekle" : (kart.claudeIstek == nil ? "Tamam" : "Onayla ve başlat")) {
                    state.onayla(kart)
                }
                .buttonStyle(.borderedProminent)
                .disabled(bekliyor || duzenleniyor)
                if kart.tur == .oneri && kart.claudeIstek == nil { aksiyonAlButonu }
                yaptimButonu
                erteleMenusu
                Button {
                    kendiOneriAcik = true
                } label: { Label("Önerimle kapat", systemImage: "person.fill.checkmark") }
                .help("Asistanın önerisi yerine kendi önerini hafızaya kaydedip kartı kapatır")
                .disabled(bekliyor)
                if !kart.konusmaVar && !konusmaAcik {
                    Button { konusmaAcik = true } label: { Label("Konuş", systemImage: "bubble.left.and.bubble.right") }
                }
                if !duzenleniyor {
                    Button { taslak = kart; duzenleniyor = true } label: { Label("Düzenle", systemImage: "pencil") }
                }
                Spacer()
                Button("Reddet") { redSoruluyor = true }.foregroundStyle(.red)
            }
        }
        .controlSize(.regular)
    }

    // MARK: Yardımcılar

    private func bag(_ yol: WritableKeyPath<Kart, String>) -> Binding<String> {
        Binding(get: { taslak?[keyPath: yol] ?? "" }, set: { taslak?[keyPath: yol] = $0 })
    }

    private var etiket: String {
        switch kart.tur { case .soru: "SORU"; case .oneri: "ÖNERİ"; case .gorev: "YAPILACAK"; case .bilgi: "NOT" }
    }
    private var ikon: String {
        switch kart.tur { case .soru: "questionmark.bubble"; case .oneri: "lightbulb"; case .gorev: "checklist"; case .bilgi: "text.bubble" }
    }
    private var renk: Color {
        switch kart.tur { case .soru: .orange; case .oneri: .purple; case .gorev: .blue; case .bilgi: .teal }
    }

    private func gonder() {
        Dikte.shared.iptal()
        let m = mesaj.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !m.isEmpty, !bekliyor else { return }
        mesaj = ""
        state.kartaYaz(kart, m)
    }
}

struct BekciKutusu: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                if state.bekciBulgulari.isEmpty {
                    Text(state.sonBekciTarama == nil ? "Henüz tarama yapılmadı." : "Her şey yolunda görünüyor.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(state.bekciBulgulari, id: \.anahtar) { b in
                        HStack(alignment: .top, spacing: 8) {
                            Circle().fill(b.oncelik == 0 ? Color.red : b.oncelik == 1 ? Color.orange : Color.secondary)
                                .frame(width: 8, height: 8).padding(.top, 5)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(b.baslik).font(.callout.weight(.medium))
                                Text(b.aciklama).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                HStack {
                    if let t = state.sonBekciTarama {
                        Text("Son tarama: \(Tarih.saat.string(from: t))").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(state.bekciTariyor ? "Taranıyor…" : "Şimdi tara") { Task { await state.bekciTara() } }
                        .controlSize(.small).disabled(state.bekciTariyor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: { Label("Proje bekçisi", systemImage: "shield.lefthalf.filled") }
    }
}
