import SwiftUI

/// Mac'teki "Terminal" sekmesi: açık terminaller, ekran görüntüsü, yazma, tuşlar, yeni kabuk, kapatma
struct TerminalEkrani: View {
    @EnvironmentObject var baglanti: Baglanti
    @State private var projeler: [String] = []
    @State private var acilan: String?

    private var terminaller: [UzakTerminal] { baglanti.veri?.terminaller ?? [] }
    private var kayiplar: [UzakTerminal] { baglanti.veri?.kayipTerminaller ?? [] }

    var body: some View {
        NavigationStack {
            List {
                if !kayiplar.isEmpty {
                    Section {
                        ForEach(kayiplar) { k in
                            HStack {
                                Image(systemName: k.kabuk ? "apple.terminal" : "terminal").foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(k.ad).font(.headline)
                                    if !k.istek.isEmpty { Text(k.istek).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                }
                                Spacer()
                                Button(k.kabuk ? "Yeniden aç" : "Devam et") {
                                    baglanti.yap(UzakIstek(tip: .terminalDevam, terminalId: k.id))
                                }
                                .buttonStyle(.bordered).controlSize(.small)
                            }
                            .swipeActions {
                                Button("Unut", role: .destructive) { baglanti.yap(UzakIstek(tip: .terminalUnut, terminalId: k.id)) }
                            }
                        }
                    } header: { Text("Yeniden başlatmada kapananlar") } footer: {
                        Text("Claude Code konuşması kaldığı yerden sürdürülür.")
                    }
                }
                ForEach(terminaller) { t in
                    NavigationLink(value: t.id) { satir(t) }
                        .swipeActions {
                            Button(t.durum == "kapandı" ? "Kaldır" : "Kapat", role: .destructive) {
                                baglanti.yap(UzakIstek(tip: .terminalKapat, terminalId: t.id), tekrarla: false)
                            }
                        }
                }
            }
            .overlay {
                if terminaller.isEmpty && kayiplar.isEmpty {
                    ContentUnavailableView("Açık terminal yok", systemImage: "terminal",
                                           description: Text("Sağ üstteki + ile bir projede kabuk açabilirsin. Sohbette \"Aksiyon Al\" dediğinde Claude Code işi de burada görünür."))
                }
            }
            .navigationTitle("Terminal")
            .navigationDestination(for: String.self) { id in TerminalDetay(id: id) }
            .navigationDestination(item: $acilan) { id in TerminalDetay(id: id) }
            .onChange(of: baglanti.acilacakTerminal, initial: true) { _, id in
                guard let id else { return }
                baglanti.acilacakTerminal = nil
                if !id.isEmpty { acilan = id }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Projeler klasörü") { yeniKabuk(nil) }
                        if !projeler.isEmpty {
                            Divider()
                            ForEach(projeler, id: \.self) { p in Button(p) { yeniKabuk(p) } }
                        }
                    } label: { Image(systemName: "plus") }
                    .disabled(baglanti.durum != .bagli)
                }
            }
            .mobilCerceve()
        }
        .task(id: baglanti.durum == .bagli) {
            if let y = await baglanti.sor(UzakIstek(tip: .projeler)), let l = y.liste { projeler = l }
            #if DEBUG
            if ProcessInfo.processInfo.environment["MACASISTAN_TERMINAL_AC"] == "1", let t = terminaller.first { acilan = t.id }
            #endif
        }
    }

    private func yeniKabuk(_ proje: String?) {
        Task {
            if let y = await baglanti.calistir(UzakIstek(tip: .yeniKabuk, proje: proje)), let id = y.metin { acilan = id }
        }
    }

    private func satir(_ t: UzakTerminal) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: t.kabuk ? "apple.terminal" : "terminal.fill").foregroundStyle(renk(t))
                Text(t.ad).font(.headline)
                Spacer()
                Text(t.durum).font(.caption).foregroundStyle(renk(t))
            }
            if !t.istek.isEmpty { Text(t.istek).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
        }
    }

    private func renk(_ t: UzakTerminal) -> Color {
        switch t.durum {
        case "izin bekliyor": .orange
        case "çalışıyor": .orange
        case "sıra sende": .green
        case "kapandı": .secondary
        default: .blue
        }
    }
}

/// Tek bir terminal: ekranın son satırları (görünür kaldıkça yenilenir), yazma alanı ve hızlı tuşlar
struct TerminalDetay: View {
    @EnvironmentObject var baglanti: Baglanti
    @Environment(\.dismiss) private var kapat
    let id: String
    @State private var ekran = ""
    @State private var metin = ""
    @State private var kapatSor = false
    /// Canlı yayın açılamadıysa (Mac'te tmux yok) 1,5 sn'de bir ekran görüntüsü kipi
    @State private var goruntuKipi = false
    @State private var klavyeTetik = 0
    @AppStorage("terminalYaziBoyu") private var yaziBoyu = 10.0

    private var t: UzakTerminal? { baglanti.veri?.terminaller.first { $0.id == id } }
    private var soru: TerminalSorusu? {
        baglanti.veri?.sohbet.last { $0.terminalSorusu?.oturum == id && $0.terminalSorusu?.cevap == nil }?.terminalSorusu
    }

    var body: some View {
        VStack(spacing: 0) {
            if goruntuKipi {
                goruntu
            } else {
                CanliTerminal(terminalId: id, yaziBoyu: yaziBoyu, basarisiz: { _ in goruntuKipi = true }, klavyeTetik: klavyeTetik)
                    .background(Color.black)
            }
            if let soru, t?.durum == "izin bekliyor" {
                SoruKutusu(soru: soru).padding(8)
            }
            if goruntuKipi {
                tuslar
                yazmaAlani
            }
        }
        .disabled(baglanti.durum != .bagli || t == nil || t?.durum == "kapandı")
        .navigationTitle(t?.ad ?? "Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !goruntuKipi {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { yaziBoyu = max(7, yaziBoyu - 1) } label: { Image(systemName: "textformat.size.smaller") }
                    Button { yaziBoyu = min(18, yaziBoyu + 1) } label: { Image(systemName: "textformat.size.larger") }
                    Button { klavyeTetik += 1 } label: { Image(systemName: "keyboard") }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { kapatSor = true } label: { Image(systemName: "xmark.circle") }
                    .disabled(t == nil)
            }
        }
        .confirmationDialog("Terminal kapatılsın mı?", isPresented: $kapatSor, titleVisibility: .visible) {
            Button("Kapat", role: .destructive) {
                baglanti.yap(UzakIstek(tip: .terminalKapat, terminalId: id), tekrarla: false)
                kapat()
            }
        } message: { Text("İçinde çalışan her şey sonlandırılır.") }
        .mobilCerceve()
        .task(id: goruntuKipi && baglanti.durum == .bagli) {
            guard goruntuKipi else { return }
            while !Task.isCancelled {
                if let y = await baglanti.sor(UzakIstek(tip: .terminalEkran, terminalId: id)), let e = y.metin, e != ekran { ekran = e }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    /// Yedek kip: ekranın son satırları
    private var goruntu: some View {
        GeometryReader { alan in
            ScrollViewReader { kaydir in
                ScrollView([.vertical, .horizontal]) {
                    // Kısa çıktı gerçek terminaldeki gibi sol üstten başlasın (iki yönlü kaydırmada ortalanıyordu)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(ekran.isEmpty ? "…" : ekran)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color(white: 0.92))
                            .textSelection(.enabled)
                            .fixedSize()
                            .padding(8)
                        Color.clear.frame(width: 1, height: 1).id("son")
                    }
                    .frame(minWidth: alan.size.width, minHeight: alan.size.height, alignment: .topLeading)
                }
                .background(Color.black)
                .onChange(of: ekran) { _, _ in kaydir.scrollTo("son", anchor: .bottomLeading) }
            }
        }
    }

    private var yazmaAlani: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(t?.kabuk == true ? "Komut yaz…" : "Claude Code'a yaz…", text: $metin, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button {
                let m = metin.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !m.isEmpty else { return }
                baglanti.yap(UzakIstek(tip: .terminalYaz, metin: m, terminalId: id), tekrarla: false)
                metin = ""
            } label: { Image(systemName: "return").font(.title3) }
            .buttonStyle(.borderedProminent)
            .disabled(metin.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(8)
    }

    private var tuslar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                tus("esc", "Esc")
                tus("ctrlc", "⌃C")
                tus("tab", "Tab")
                tus("yukari", "↑")
                tus("asagi", "↓")
                tus("enter", "↵")
                ForEach(["1", "2", "3", "4"], id: \.self) { tus($0, $0) }
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
        }
    }

    private func tus(_ ad: String, _ etiket: String) -> some View {
        Button(etiket) { baglanti.yap(UzakIstek(tip: .terminalTus, terminalId: id, tus: ad), tekrarla: false) }
            .buttonStyle(.bordered).controlSize(.small).font(.callout.monospaced())
    }
}
