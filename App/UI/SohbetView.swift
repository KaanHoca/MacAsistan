import SwiftUI

struct SohbetView: View {
    @EnvironmentObject var state: AppState
    @State private var metin = ""
    @FocusState private var odak: Bool
    @State private var gecmisAcik = false
    @State private var secili: ArsivSohbet?

    var body: some View {
        HStack(spacing: 0) {
            sohbetAlani
            if gecmisAcik {
                Divider()
                GecmisListesi(secili: $secili).frame(width: 260)
            }
        }
        .toolbar {
            Button { gecmisAcik.toggle() } label: {
                Label("Geçmiş sohbetler", systemImage: "clock.arrow.circlepath")
            }
            .help("Geçmiş sohbetler")
            Button { state.yeniSohbet() } label: { Label("Yeni sohbet", systemImage: "square.and.pencil") }
                .help("Bu sohbeti özetleyip arşive kaldırır ve yenisini açar")
                .disabled(state.sohbetBekliyor || state.sohbet.isEmpty)
        }
        .sheet(item: $secili) { a in ArsivDetay(arsiv: a) }
        .onAppear { odak = true }
    }

    private var sohbetAlani: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if state.sohbet.isEmpty {
                            Text("Merhaba! Çalışmaların, projelerin ya da günün hakkında bir şey sorabilirsin. \"Yarın 10'da faturayı hatırlat\" gibi şeyler de söyleyebilirsin.")
                                .foregroundStyle(.secondary).padding(.top, 30)
                        }
                        ForEach(state.sohbet) { m in
                            Balon(mesaj: m) { a in state.aksiyonBaslat(a, mesaj: m.id) }.id(m.id)
                        }
                        if state.sohbetBekliyor {
                            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Düşünüyor…").foregroundStyle(.secondary) }
                                .id("bekliyor")
                        }
                    }
                    .padding(16)
                }
                .onChange(of: state.sohbet.count) { _, _ in
                    withAnimation { proxy.scrollTo(state.sohbet.last?.id, anchor: .bottom) }
                }
                .onChange(of: state.sohbetBekliyor) { _, b in
                    if b { withAnimation { proxy.scrollTo("bekliyor", anchor: .bottom) } }
                }
                .onAppear { proxy.scrollTo(state.sohbet.last?.id, anchor: .bottom) }
            }
            Divider()
            HStack(alignment: .bottom) {
                TextField("Yaz…", text: $metin, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .focused($odak)
                    .onSubmit(gonder)
                    .padding(8)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                MikrofonButonu(metin: $metin)
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .padding(.bottom, 8)
                Button(action: gonder) { Image(systemName: "paperplane.fill") }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(state.sohbetBekliyor || metin.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(12)
        }
    }

    private func gonder() {
        Dikte.shared.iptal()
        let m = metin
        metin = ""
        state.gonder(m)
    }
}

struct Balon: View {
    let mesaj: SohbetMesaji
    /// nil ise aksiyonlar salt okunur gösterilir (ör. arşiv)
    var aksiyonAl: ((AksiyonOnerisi) -> Void)? = nil

    var body: some View {
        HStack {
            if mesaj.rol == .sen { Spacer(minLength: 60) }
            VStack(alignment: .leading, spacing: 8) {
                Text(LocalizedStringKey(mesaj.metin))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(mesaj.aksiyonlar ?? []) { a in AksiyonKutusu(aksiyon: a, aksiyonAl: aksiyonAl) }
                if let s = mesaj.terminalSorusu { TerminalSorusuKutusu(soru: s, cevaplanabilir: aksiyonAl != nil) }
            }
            .padding(10)
            .background(mesaj.rol == .sen ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 12))
            if mesaj.rol == .asistan { Spacer(minLength: 60) }
        }
    }
}

/// Asistanın önerdiği Claude Code işi ya da kabuk komutu + onay butonu.
/// O projede açık uygun bir terminal varsa iş oraya gider ("Terminale gönder").
struct AksiyonKutusu: View {
    let aksiyon: AksiyonOnerisi
    var aksiyonAl: ((AksiyonOnerisi) -> Void)?
    @State private var acik = false
    @ObservedObject private var terminal = TerminalYonetici.shared

    private var kabuk: Bool { aksiyon.kabuk == true }
    /// Gideceği açık terminal (kabukta meşguliyet onay anında kontrol edilir)
    private var hedef: TerminalOturumu? {
        terminal.hedef(tur: kabuk ? .kabuk : .claude, proje: aksiyon.proje, oturum: aksiyon.oturum)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label((kabuk ? "Komut" : "Claude Code") + (aksiyon.proje.map { " · \($0)" } ?? ""),
                  systemImage: kabuk ? "apple.terminal" : "terminal")
                .font(.caption.bold()).foregroundStyle(.orange)
            Text(aksiyon.istek).font(kabuk ? .callout.monospaced() : .callout)
                .lineLimit(acik ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .onTapGesture { acik.toggle() }
            HStack {
                if let t = aksiyon.baslatildi {
                    Label("\(aksiyon.sonuc ?? "Başlatıldı") · \(Tarih.saat.string(from: t))", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(.green)
                    if let aksiyonAl {
                        Button("Tekrar") { aksiyonAl(aksiyon) }.controlSize(.small)
                    }
                } else if let aksiyonAl {
                    Button { aksiyonAl(aksiyon) } label: { Label(butonMetni, systemImage: hedef == nil ? "play.fill" : "arrow.turn.down.right") }
                        .buttonStyle(.borderedProminent).tint(.orange).controlSize(.small)
                        .help(yardim)
                    if let o = hedef {
                        Text("→ \(o.ad) terminali\(o.durum == .calisiyor ? " (çalışıyor, sıraya girer)" : "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.orange.opacity(0.25)))
    }

    private var butonMetni: String {
        if hedef != nil { return kabuk ? "Terminalde çalıştır" : "Terminale gönder" }
        return kabuk ? "Çalıştır" : "Aksiyon Al"
    }

    private var yardim: String {
        let yer = aksiyon.proje ?? "Projeler"
        if let o = hedef {
            return kabuk ? "Komutu açık \(o.ad) terminalinde çalıştırır (orada bir şey çalışıyorsa yeni terminal açar)"
                         : "İsteği açık \(o.ad) terminalindeki Claude Code'a yazar"
        }
        return kabuk ? "Komutu \(yer) klasöründe yeni bir terminalde çalıştırır"
                     : "Bu isteği \(yer) klasöründe Claude Code ile yeni bir terminalde başlatır"
    }
}

/// Terminaldeki Claude Code'un sorusu: ekrandaki ayrıntı + her seçenek için buton + reddet
struct TerminalSorusuKutusu: View {
    let soru: TerminalSorusu
    var cevaplanabilir = true
    @ObservedObject private var terminal = TerminalYonetici.shared

    /// Soru hâlâ o terminalde bekliyor mu (terminalden cevaplandıysa ya da kapandıysa butonlar gizlenir)
    private var gecerli: Bool {
        terminal.oturumlar.first { $0.id == soru.oturum }?.soru?.id == soru.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !soru.ayrinti.isEmpty {
                Text(soru.ayrinti).font(.caption.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
            }
            Text(soru.soru).font(.callout.weight(.medium))
            if let c = soru.cevap {
                Label(c == "geçersiz" ? "Gönderilmedi: ekranda bu soru artık yoktu" : "Cevap: \(c)",
                      systemImage: c == "geçersiz" ? "exclamationmark.triangle" : "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(c == "geçersiz" ? .orange : .green)
            } else if cevaplanabilir && gecerli {
                ForEach(soru.secenekler, id: \.self) { s in
                    Button { AppState.shared.terminalSorusunuCevapla(soru.id, secim: s) } label: {
                        Text("\(s.no). \(s.metin)").lineLimit(2).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .controlSize(.small)
                    .tint(s.no == "1" ? .orange : nil)
                    .buttonStyle(.bordered)
                }
                HStack {
                    Button("Reddet (Esc)", role: .destructive) { AppState.shared.terminalSorusunuCevapla(soru.id, secim: nil) }
                        .controlSize(.small)
                    Button("Terminale git") {
                        TerminalYonetici.shared.secili = soru.oturum
                        TerminalYonetici.shared.goster()
                    }
                    .controlSize(.small).buttonStyle(.link)
                }
            } else {
                Text("Bu soru artık beklemiyor (terminalde cevaplanmış ya da kapanmış).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.blue.opacity(0.25)))
    }
}

// MARK: - Geçmiş sohbetler

struct GecmisListesi: View {
    @EnvironmentObject var state: AppState
    @Binding var secili: ArsivSohbet?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Geçmiş sohbetler").font(.headline).padding(12)
            if state.arsiv.isEmpty {
                Text("Henüz arşivlenmiş sohbet yok. \"Yeni sohbet\" dediğinde eskisi buraya gelir.")
                    .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 12)
                Spacer()
            } else {
                List(state.arsiv) { a in
                    Button { secili = a } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(a.baslik).font(.callout.weight(.medium)).lineLimit(2)
                            Text(ArsivDetay.tarih(a)).font(.caption2).foregroundStyle(.secondary)
                            if let o = a.ozet {
                                Text(o).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            } else {
                                HStack(spacing: 4) {
                                    ProgressView().controlSize(.mini)
                                    Text("Özetleniyor…").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Devam et") { state.sohbeteDevamEt(a) }
                        Button("Sil", role: .destructive) { state.arsivSil(a) }
                    }
                }
            }
        }
    }
}

struct ArsivDetay: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var kapat
    let arsiv: ArsivSohbet
    @State private var silOnay = false

    static func tarih(_ a: ArsivSohbet) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "tr_TR"); f.dateFormat = "d MMMM EEEE, HH:mm"
        return f.string(from: a.baslangic) + " · \(a.mesajlar.count) mesaj"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(arsiv.baslik).font(.title3.weight(.semibold))
                Text(Self.tarih(arsiv)).font(.caption).foregroundStyle(.secondary)
                if let o = arsiv.ozet {
                    Text(o).font(.callout).padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        .textSelection(.enabled)
                }
            }
            .padding(16)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(arsiv.mesajlar) { m in Balon(mesaj: m) }
                }
                .padding(16)
            }
            Divider()
            HStack {
                Button(role: .destructive) { silOnay = true } label: { Label("Sil", systemImage: "trash") }
                Spacer()
                Button("Kapat") { kapat() }.keyboardShortcut(.cancelAction)
                Button("Bu sohbete devam et") {
                    state.sohbeteDevamEt(arsiv)
                    kapat()
                }
                .buttonStyle(.borderedProminent)
                .disabled(state.sohbetBekliyor)
            }
            .padding(12)
        }
        .frame(width: 560, height: 520)
        .confirmationDialog("Bu sohbet kalıcı olarak silinsin mi?", isPresented: $silOnay) {
            Button("Sil", role: .destructive) { state.arsivSil(arsiv); kapat() }
        } message: {
            Text("Günlüğe yazılan özet ve öğrendikleri silinmez.")
        }
    }
}
