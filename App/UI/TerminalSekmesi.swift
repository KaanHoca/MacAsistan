import SwiftUI
import AppKit
import SwiftTerm

/// MacAsistan'ın içinden başlatılan bir Claude Code oturumu. Terminal görünümü oturum boyunca yaşar,
/// sekme değişse de pencere kapansa da süreç sürer.
@MainActor
final class TerminalOturumu: ObservableObject, Identifiable {
    enum Durum: Equatable { case basliyor, calisiyor, sirasende, kapandi(Int32?) }

    let id: String              // Claude Code --session-id; hook olaylarıyla eşleşir
    let proje: String?
    let istek: String
    let baslangic = Date.now
    @Published var durum: Durum = .basliyor
    @Published var sonYanit: String?
    let gorunum: TerminalGorunumu

    init(id: String, proje: String?, istek: String) {
        self.id = id
        self.proje = proje
        self.istek = istek
        self.gorunum = TerminalGorunumu(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
    }

    var bitti: Bool { if case .kapandi = durum { true } else { false } }
}

/// ⌘C/⌘V menü olmadan da çalışsın diye (menü çubuğu uygulamasında ana menü görünmez)
final class TerminalGorunumu: LocalProcessTerminalView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "c": copy(self); return true
        case "v": paste(self); return true
        case "a": selectAll(self); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }
}

/// Uygulama içi terminal oturumlarını yönetir; Claude Code bitince/cevap verince asistana haber verir.
@MainActor
final class TerminalYonetici: NSObject, ObservableObject, LocalProcessTerminalViewDelegate {
    static let shared = TerminalYonetici()

    @Published private(set) var oturumlar: [TerminalOturumu] = []
    @Published var secili: String?

    /// Claude Code bir cevabı bitirdiğinde (sıra kullanıcıda) ya da süreç kapandığında
    var onHaber: ((TerminalOturumu, String) -> Void)?

    var calisanSayisi: Int { oturumlar.filter { $0.durum == .calisiyor || $0.durum == .basliyor }.count }

    func baslat(dizin: URL, proje: String?, istek: String) {
        let sid = UUID().uuidString.lowercased()
        let o = TerminalOturumu(id: sid, proje: proje, istek: istek)
        o.gorunum.processDelegate = self

        let script = """
        cd \(Aksiyon.tirnak(dizin.path)) || exit 1
        printf '\\033[2mMacAsistan → Claude Code (%s)\\033[0m\\n' \(Aksiyon.tirnak(dizin.lastPathComponent))
        claude --session-id \(sid) \(Aksiyon.tirnak(istek))
        """
        var env = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        env.append("LANG=tr_TR.UTF-8")
        env.append("HOME=\(Paths.home.path)")
        env.append("USER=\(NSUserName())")
        env.append("PATH=\(Paths.home.path)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        o.gorunum.startProcess(executable: "/bin/zsh", args: ["-l", "-c", script], environment: env)

        oturumlar.insert(o, at: 0)
        secili = o.id
        goster()
    }

    func kapat(_ o: TerminalOturumu) {
        if !o.bitti { o.gorunum.terminate() }
        oturumlar.removeAll { $0.id == o.id }
        if secili == o.id { secili = oturumlar.first?.id }
    }

    /// Bitmiş (kapanmış) oturumları listeden temizler
    func bitenleriTemizle() {
        for o in oturumlar where o.bitti { kapat(o) }
    }

    /// Asistanın gördüğü kısa kimlik (session-id'nin ilk 8 karakteri)
    static func kisaId(_ o: TerminalOturumu) -> String { String(o.id.prefix(8)) }

    /// Asistanın isteğiyle kapatma. Claude Code hâlâ çalışıyorsa (sıra kullanıcıda değilse) yarıda kesmez.
    /// Dönüş: sohbete yazılacak kısa not
    func asistanKapat(_ kimlik: String) -> String {
        let k = kimlik.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let adaylar = k == "hepsi" ? oturumlar : oturumlar.filter { !k.isEmpty && $0.id.hasPrefix(k) }
        guard !adaylar.isEmpty else { return "⚠️ Kapatılacak terminal bulunamadı (\(kimlik))." }
        var kapanan: [String] = [], atlanan: [String] = []
        for o in adaylar {
            let ad = o.proje ?? "Projeler"
            if o.durum == .calisiyor || o.durum == .basliyor {
                atlanan.append(ad)
            } else {
                kapat(o)
                kapanan.append(ad)
            }
        }
        var notlar: [String] = []
        if !kapanan.isEmpty { notlar.append("🖥️ Terminal kapatıldı: \(kapanan.joined(separator: ", "))") }
        if !atlanan.isEmpty { notlar.append("⏳ Claude Code hâlâ çalıştığı için kapatmadım: \(atlanan.joined(separator: ", "))") }
        return notlar.joined(separator: "\n")
    }

    /// Sohbet bağlamı için açık oturumların özeti
    var baglamMetni: String {
        guard !oturumlar.isEmpty else { return "yok" }
        return oturumlar.map { o in
            let durum = switch o.durum {
            case .basliyor, .calisiyor: "çalışıyor"
            case .sirasende: "cevap verdi, sıra kullanıcıda"
            case .kapandi: "kapandı"
            }
            return "- [\(Self.kisaId(o))] \(o.proje ?? "Projeler") · \(durum) · istek: \(o.istek.prefix(100))"
        }.joined(separator: "\n")
    }

    func goster() {
        AnaPencere.goster(.terminal)
        odakla()
    }

    func odakla() {
        guard let o = oturumlar.first(where: { $0.id == secili }) else { return }
        // Sekme yeni açıldıysa görünüm pencereye bir sonraki çizimde takılır
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { o.gorunum.window?.makeFirstResponder(o.gorunum) }
    }

    /// Kullanıcı şu an bu oturuma bakıyor mu (bakıyorsa bildirim gereksiz)
    func bakiliyor(_ o: TerminalOturumu) -> Bool {
        AnaPencere.onde && AppState.shared.sekme == .terminal && secili == o.id
    }

    /// ClaudeObserver'ın hook'lardan derlediği durumla eşitle
    func hookGuncelle(_ hook: [String: ClaudeObserver.Oturum]) {
        for o in oturumlar where !o.bitti {
            guard let h = hook[o.id] else { continue }
            if h.calisiyor {
                o.durum = .calisiyor
            } else if o.durum == .calisiyor {
                o.durum = .sirasende
                o.sonYanit = h.sonYanit
                onHaber?(o, h.sonYanit ?? "")
            }
        }
    }

    // MARK: - LocalProcessTerminalViewDelegate

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor in
            guard let o = self.oturumlar.first(where: { $0.gorunum === source }) else { return }
            let kod = exitCode.map { " (çıkış kodu \($0))" } ?? ""
            o.gorunum.feed(text: "\r\n\u{1b}[2m[Claude Code kapandı\(kod)]\u{1b}[0m\r\n")
            let oncekiDurum = o.durum
            o.durum = .kapandi(exitCode)
            // Cevap zaten haber verildiyse kapanış için ikinci kez rahatsız etme
            if oncekiDurum != .sirasende { self.onHaber?(o, o.sonYanit ?? "") }
        }
    }
}

// MARK: - Görünüm

/// Ana penceredeki "Terminal" sekmesi: solda oturumlar, sağda seçili oturumun terminali
struct TerminalSekmesi: View {
    @EnvironmentObject var yonetici: TerminalYonetici

    var body: some View {
        if yonetici.oturumlar.isEmpty {
            ContentUnavailableView("Çalışan Claude Code işi yok", systemImage: "terminal",
                                   description: Text("Sohbette ya da bir kartta \"Aksiyon Al\" dediğinde iş burada açılır; bitince asistan sohbete haber verir."))
        } else {
            oturumListesi
        }
    }

    private var oturumListesi: some View {
        HStack(spacing: 0) {
            List(selection: $yonetici.secili) {
                ForEach(yonetici.oturumlar) { o in
                    OturumSatiri(oturum: o) { yonetici.kapat(o) }.tag(o.id)
                        .contextMenu {
                            Button(o.bitti ? "Listeden kaldır" : "Durdur ve kaldır") { yonetici.kapat(o) }
                        }
                }
            }
            .listStyle(.sidebar)
            .frame(width: 230)
            .safeAreaInset(edge: .bottom) {
                if yonetici.oturumlar.contains(where: \.bitti) {
                    Button("Bitenleri temizle") { yonetici.bitenleriTemizle() }
                        .buttonStyle(.borderless).controlSize(.small).padding(8)
                }
            }

            Divider()

            VStack(spacing: 0) {
                if let o = seciliOturum { ust(o); Divider() }
                TerminalKapsayici(gorunum: seciliOturum?.gorunum)
                    .padding(6)
            }
            .background(SwiftUI.Color(nsColor: .textBackgroundColor))
        }
        .onChange(of: yonetici.secili) { _, _ in yonetici.odakla() }
        .onAppear { yonetici.odakla() }
    }

    private var seciliOturum: TerminalOturumu? { yonetici.oturumlar.first { $0.id == yonetici.secili } }

    /// Seçili terminalin üst şeridi: ne çalışıyor + kapatma
    private func ust(_ o: TerminalOturumu) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "terminal").foregroundStyle(.secondary)
            Text(o.proje ?? "Projeler").font(.callout.weight(.semibold))
            Text(o.istek).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            Spacer()
            Button(role: o.bitti ? nil : .destructive) { yonetici.kapat(o) } label: {
                Label(o.bitti ? "Kapat" : "Durdur ve kapat", systemImage: "xmark.circle")
            }
            .controlSize(.small)
            .help(o.bitti ? "Bu terminali listeden kaldırır" : "Claude Code'u sonlandırır ve terminali kapatır")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }
}

private struct OturumSatiri: View {
    @ObservedObject var oturum: TerminalOturumu
    let kapat: () -> Void
    @State private var uzerinde = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: ikon.0).foregroundStyle(ikon.1)
                Text(oturum.proje ?? "Projeler").font(.callout.weight(.semibold)).lineLimit(1)
                Spacer()
                if uzerinde {
                    Button(action: kapat) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .help(oturum.bitti ? "Listeden kaldır" : "Durdur ve kapat")
                } else {
                    Text(oturum.baslangic, style: .time).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Text(oturum.istek).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Text(durumMetni).font(.caption2).foregroundStyle(ikon.1)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { uzerinde = $0 }
    }

    private var ikon: (String, SwiftUI.Color) {
        switch oturum.durum {
        case .basliyor, .calisiyor: ("terminal.fill", .orange)
        case .sirasende: ("checkmark.bubble.fill", .green)
        case .kapandi(let k): (k == 0 || k == nil ? "checkmark.circle" : "xmark.octagon", k == 0 || k == nil ? .secondary : .red)
        }
    }

    private var durumMetni: String {
        switch oturum.durum {
        case .basliyor: "başlıyor…"
        case .calisiyor: "çalışıyor…"
        case .sirasende: "cevap verdi · sıra sende"
        case .kapandi: "kapandı"
        }
    }
}

/// Seçili oturumun kalıcı terminal görünümünü sabit bir kapsayıcıya takar (görünüm yeniden yaratılmaz)
private struct TerminalKapsayici: NSViewRepresentable {
    let gorunum: TerminalGorunumu?

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ kap: NSView, context: Context) {
        guard kap.subviews.first !== gorunum else { return }
        kap.subviews.forEach { $0.removeFromSuperview() }
        guard let gorunum else { return }
        gorunum.translatesAutoresizingMaskIntoConstraints = false
        kap.addSubview(gorunum)
        NSLayoutConstraint.activate([
            gorunum.leadingAnchor.constraint(equalTo: kap.leadingAnchor),
            gorunum.trailingAnchor.constraint(equalTo: kap.trailingAnchor),
            gorunum.topAnchor.constraint(equalTo: kap.topAnchor),
            gorunum.bottomAnchor.constraint(equalTo: kap.bottomAnchor),
        ])
    }
}
