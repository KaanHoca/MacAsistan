import SwiftUI
import AppKit
import SwiftTerm

/// MacAsistan'ın içindeki bir terminal: Claude Code işi ya da bir proje klasöründe düz kabuk.
/// Terminal görünümü oturum boyunca yaşar; tmux varsa süreç uygulama kapansa/çökse bile sürer
/// ve MacAsistan yeniden açılınca kaldığı yerden bağlanır.
@MainActor
final class TerminalOturumu: ObservableObject, Identifiable {
    enum Durum: Equatable { case basliyor, calisiyor, sirasende, kapandi(Int32?) }
    enum Tur: String, Codable { case claude, kabuk }

    let id: String              // Claude Code --session-id (hook olaylarıyla eşleşir) ve tmux oturum adı
    let tur: Tur
    let proje: String?
    let istek: String           // Claude Code isteği; kabukta boş
    let dizin: String
    let baslangic: Date
    @Published var durum: Durum = .basliyor {
        didSet { if durum == .calisiyor, oldValue != .calisiyor { calismaBaslangici = .now } }
    }
    /// Claude Code'un şu anki işe başladığı an (canlı kartta süre sayacı)
    var calismaBaslangici: Date?
    @Published var sonYanit: String?
    /// Ekranda cevap bekleyen soru (izin isteği vb.)
    @Published var soru: TerminalSorusu?
    let gorunum: TerminalGorunumu
    /// Kopan tmux istemcisini yeniden bağlarken döngüye girmemek için
    var sonBaglanma = Date.distantPast

    init(id: String, tur: Tur, proje: String?, istek: String, dizin: String, baslangic: Date = .now) {
        self.id = id
        self.tur = tur
        self.proje = proje
        self.istek = istek
        self.dizin = dizin
        self.baslangic = baslangic
        self.gorunum = TerminalGorunumu(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        TerminalGorunumu.kaydirmayiYakala()
    }

    var bitti: Bool { if case .kapandi = durum { true } else { false } }
    var ad: String { proje ?? "Projeler" }
    var kayit: Kayit { Kayit(id: id, tur: tur, proje: proje, istek: istek, dizin: dizin, baslangic: baslangic) }

    /// Yeniden açılışta oturumu tanımak için diske yazılan bilgi
    struct Kayit: Codable {
        var id: String, tur: Tur, proje: String?, istek: String, dizin: String, baslangic: Date
    }
}

/// ⌘A ana menüde "Tümünü Seç" olmasa da terminalde çalışsın
final class TerminalGorunumu: LocalProcessTerminalView {
    /// Trackpad'in küçük kaydırma adımları biriktirilir; yaklaşık bir satır olunca tek tekerlek olayı gider
    private var kaydirmaBirikimi: CGFloat = 0

    /// tmux kendi ekranında (alternate screen) çalışır; terminal görünümünün kendi geçmişi boştur ve
    /// SwiftTerm tekerleği uygulamaya iletmez, bu yüzden kaydırma hiçbir şey yapmıyordu. Fare izleme açıksa
    /// (tmux mouse on) tekerleği tmux'a gönder; tmux kendi geçmişinde kaydırma kipine geçer.
    /// SwiftTerm'in scrollWheel'i ezilemediği için olay, görünüme ulaşmadan yerel izleyiciyle yakalanır.
    /// Dönüş: olay işlendi mi
    func tmuxaKaydir(_ event: NSEvent) -> Bool {
        guard terminal.mouseMode != .off else { return false }
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 14 : event.deltaY
        kaydirmaBirikimi += dy
        let adim = Int(kaydirmaBirikimi.rounded(.towardZero))
        guard adim != 0 else { return true }
        kaydirmaBirikimi -= CGFloat(adim)
        let dugme = terminal.encodeButton(button: adim > 0 ? 4 : 5, release: false, shift: false, meta: false, control: false)
        for _ in 0..<min(abs(adim), 8) { terminal.sendEvent(buttonFlags: dugme, x: 0, y: 0) }
        return true
    }

    private static var kaydirmaIzleyicisi: Any?

    /// İmleç bir terminalin üzerindeyken tekerlek olaylarını tmux'a yönlendirir (bir kez kurulur)
    static func kaydirmayiYakala() {
        guard kaydirmaIzleyicisi == nil else { return }
        kaydirmaIzleyicisi = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { olay in
            // hitTest noktayı görünümün üst görünümünün koordinatlarında bekler
            guard let icerik = olay.window?.contentView,
                  let vurulan = icerik.hitTest(icerik.superview?.convert(olay.locationInWindow, from: nil) ?? olay.locationInWindow)
            else { return olay }
            var v: NSView? = vurulan
            while let g = v, !(g is TerminalGorunumu) { v = g.superview }
            guard let t = v as? TerminalGorunumu else { return olay }
            return t.tmuxaKaydir(olay) ? nil : olay
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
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

/// MacAsistan'a ayrılmış tmux sunucusu (kendi soketi ve ayarlarıyla; kullanıcının tmux'una dokunmaz)
enum Tmux {
    static let yol: String? = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }
    static var kurulu: Bool { yol != nil }
    private static let soket = "macasistan"
    private static var ayarDosyasi: URL { Paths.root.appendingPathComponent("tmux.conf") }

    /// Durum çubuğu yok, önek tuşu yok (tüm tuşlar uygulamaya gider), fareyle kaydırma ve seçme,
    /// seçilen metin OSC 52 ile macOS panosuna
    private static let ayarlar = """
    set -g status off
    set -g prefix None
    unbind C-b
    set -g mouse on
    set -g history-limit 50000
    set -s escape-time 0
    set -g default-terminal "tmux-256color"
    set -as terminal-features ",xterm-256color:RGB:clipboard"
    set -s set-clipboard on
    set -g allow-rename off
    set -g focus-events on
    setw -g aggressive-resize on
    """

    static var temel: [String] { ["-L", soket, "-f", ayarDosyasi.path] }

    static func hazirla() {
        try? ayarlar.write(to: ayarDosyasi, atomically: true, encoding: .utf8)
        // Sunucu önceki açılıştan sürüyorsa yeni ayarları ona da uygula
        calistir(["source-file", ayarDosyasi.path])
    }

    /// Kısa tmux komutu; çıktıyı döndürür (hata ya da tmux yoksa nil)
    @discardableResult
    static func calistir(_ args: [String]) -> String? {
        guard let yol else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: yol)
        p.arguments = temel + args
        let cikti = Pipe()
        p.standardOutput = cikti
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let veri = cikti.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: veri, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var oturumlar: Set<String> {
        Set((calistir(["list-sessions", "-F", "#{session_name}"]) ?? "").split(separator: "\n").map(String.init))
    }

    static func oturumVar(_ id: String) -> Bool { calistir(["has-session", "-t", "=\(id)"]) != nil }
    static func kapat(_ id: String) { calistir(["kill-session", "-t", "=\(id)"]) }
    /// Panede şu an önde çalışan komut (ör. zsh, npm, node)
    static func ondekiKomut(_ id: String) -> String? { calistir(["display-message", "-p", "-t", "=\(id):", "#{pane_current_command}"]) }
}

/// Uygulama içi terminal oturumlarını yönetir; Claude Code bitince/cevap verince asistana haber verir.
@MainActor
final class TerminalYonetici: NSObject, ObservableObject, LocalProcessTerminalViewDelegate {
    static let shared = TerminalYonetici()

    @Published private(set) var oturumlar: [TerminalOturumu] = []
    @Published var secili: String?
    /// Mac yeniden başladığında (tmux kapandığında) kaybolan oturumlar; devam ettirilebilir ya da unutulabilir
    @Published private(set) var kayiplar: [TerminalOturumu.Kayit] = []
    /// Açılışta yeni kayıp oturum bulundu (sayı)
    var onKayip: ((Int) -> Void)?

    /// Claude Code bir cevabı bitirdiğinde (sıra kullanıcıda) ya da süreç kapandığında
    var onHaber: ((TerminalOturumu, String) -> Void)?
    /// Claude Code ekranda seçimli bir soruyla (izin vb.) kullanıcıyı bekliyor
    var onSoru: ((TerminalOturumu, TerminalSorusu) -> Void)?

    private var kayitDosyasi: URL { Paths.root.appendingPathComponent("terminaller.json") }
    private var kayipDosyasi: URL { Paths.root.appendingPathComponent("kayip-terminaller.json") }
    private static let bosKabuklar: Set<String> = ["zsh", "-zsh", "bash", "-bash", "sh", "login", "fish"]

    var acikSayisi: Int { oturumlar.filter { !$0.bitti }.count }
    var calisanSayisi: Int { oturumlar.filter { $0.durum == .calisiyor || $0.durum == .basliyor }.count }
    var seciliOturum: TerminalOturumu? { oturumlar.first { $0.id == secili } }

    private var ortam: [String] {
        var env = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        env.append("COLORTERM=truecolor")
        env.append("LANG=tr_TR.UTF-8")
        env.append("HOME=\(Paths.home.path)")
        env.append("USER=\(NSUserName())")
        env.append("PATH=\(Self.yolDegiskeni)")
        return env
    }
    private static let yolDegiskeni = "\(Paths.home.path)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    // MARK: Başlatma

    /// Claude Code işini bir proje klasöründe başlatır
    func baslat(dizin: URL, proje: String?, istek: String) {
        let sid = UUID().uuidString.lowercased()
        let script = """
        printf '\\033[2mMacAsistan → Claude Code (%s)\\033[0m\\n' \(Aksiyon.tirnak(dizin.lastPathComponent))
        claude --session-id \(sid) \(Aksiyon.tirnak(istek))
        """
        ac(TerminalOturumu(id: sid, tur: .claude, proje: proje, istek: istek, dizin: dizin.path),
           komut: ["/bin/zsh", "-l", "-c", script])
    }

    /// Bir proje klasöründe (proje nil ise Projeler'de) düz zsh açar
    @discardableResult
    func yeniKabuk(proje: String?) -> TerminalOturumu {
        var dizin = Paths.projeler
        if let proje { dizin = Paths.projeler.appendingPathComponent(proje) }
        if !FileManager.default.fileExists(atPath: dizin.path) { dizin = Paths.projeler }
        let o = TerminalOturumu(id: "kabuk-" + UUID().uuidString.lowercased().prefix(8), tur: .kabuk,
                                proje: proje, istek: "", dizin: dizin.path)
        ac(o, komut: ["/bin/zsh", "-l"])
        return o
    }

    /// ⌘T: seçili terminalin projesinde yeni kabuk
    func yeniKabukSecilideki() { yeniKabuk(proje: seciliOturum?.proje) }

    private func ac(_ o: TerminalOturumu, komut: [String]) {
        o.gorunum.processDelegate = self
        if let tmux = Tmux.yol {
            o.sonBaglanma = .now
            o.gorunum.startProcess(executable: tmux, args: Tmux.temel + [
                "new-session", "-A", "-s", o.id, "-c", o.dizin,
                "-e", "PATH=\(Self.yolDegiskeni)", "-e", "LANG=tr_TR.UTF-8", "-e", "COLORTERM=truecolor",
            ] + komut, environment: ortam, currentDirectory: o.dizin)
        } else {
            o.gorunum.startProcess(executable: komut[0], args: Array(komut.dropFirst()), environment: ortam,
                                   currentDirectory: o.dizin)
        }
        if o.tur == .kabuk { o.durum = .calisiyor }
        oturumlar.insert(o, at: 0)
        secili = o.id
        kaydet()
        goster()
    }

    // MARK: Açık terminale iş gönderme

    /// Claude Code o an çalışırken gelen istekler; sıra kullanıcıya geçince sırayla yazılır
    private var bekleyenler: [String: [String]] = [:]

    /// Bir önerinin gideceği açık terminal: önce asistanın seçtiği oturum, yoksa aynı projedeki ilk uygun oturum.
    /// `bosta`: yalnız önünde komut çalışmayan kabuklar (tmux sorgusu yapar; görünüm gövdesinden çağırma)
    func hedef(tur: TerminalOturumu.Tur, proje: String?, oturum: String? = nil, bosta: Bool = false) -> TerminalOturumu? {
        let adaylar = oturumlar.filter { $0.tur == tur && !$0.bitti && (!bosta || !mesgul($0)) }
        if let k = oturum?.trimmingCharacters(in: .whitespaces).lowercased(), !k.isEmpty,
           let o = adaylar.first(where: { $0.id.hasPrefix(k) }) { return o }
        guard let proje else { return nil }
        return adaylar.first { $0.proje?.caseInsensitiveCompare(proje) == .orderedSame }
    }

    /// İsteği açık Claude Code oturumuna yazar. Claude çalışıyorsa sıraya alır (false döner).
    @discardableResult
    func claudeyaGonder(_ o: TerminalOturumu, istek: String) -> Bool {
        sec(o)
        if o.durum == .calisiyor || o.durum == .basliyor {
            bekleyenler[o.id, default: []].append(istek)
            return false
        }
        yaz(o, istek)
        return true
    }

    /// Terminale kullanıcı yazmış gibi metin + Enter gönderir. Çok satırlıysa yapıştırma (bracketed paste)
    /// olarak gider ki satır sonları erken gönderilmesin.
    func yaz(_ o: TerminalOturumu, _ metin: String) {
        let temiz = metin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !temiz.isEmpty, !o.bitti else { return }
        let govde = temiz.contains("\n") ? "\u{1b}[200~\(temiz)\u{1b}[201~" : temiz
        o.gorunum.send(source: o.gorunum, data: ArraySlice(Array(govde.utf8)))
        // Claude Code yapıştırmayı işlemeden Enter gelirse metnin parçası sayılabiliyor
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            o.gorunum.send(source: o.gorunum, data: ArraySlice(Array("\r".utf8)))
        }
    }

    func sec(_ o: TerminalOturumu) {
        secili = o.id
        goster()
    }

    /// Görünür ekran + son `satir` satırlık geçmiş, sarılmış satırlar birleştirilmiş
    func ekran(_ o: TerminalOturumu, satir: Int) -> String? {
        guard Tmux.kurulu, !o.bitti else { return nil }
        return Tmux.calistir(["capture-pane", "-p", "-J", "-t", "=\(o.id):", "-S", "-\(satir)"])
    }

    /// Ekranın son satırları (asistan terminalde ne olduğunu görsün diye)
    private func ekranSonu(_ o: TerminalOturumu, satir: Int = 25) -> String? {
        guard let metin = ekran(o, satir: satir) else { return nil }
        let temiz = metin.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        return temiz.isEmpty ? nil : String(temiz.suffix(1200))
    }

    // MARK: Claude Code'un soruları (izin vb.)

    /// Hook: Claude Code kullanıcıyı bekliyor. Yalnız bizim terminallerimizdeki oturumlar cevaplanabilir.
    func bildirimGeldi(oturum sid: String, tur: String, mesaj: String) {
        // idle_prompt: cevap verip bekliyor — Stop zaten haber veriyor
        guard tur != "idle_prompt", tur != "auth_success",
              let o = oturumlar.first(where: { $0.id == sid && $0.tur == .claude && !$0.bitti }) else { return }
        soruyuOku(o, izin: tur == "permission_prompt", deneme: 0)
    }

    /// Hook olayı dosya yoklamasıyla gecikmeli gelir, ekran çoktan çizilmiştir; yine de çizim
    /// yetişmediyse kısa aralıklarla birkaç kez dener
    private func soruyuOku(_ o: TerminalOturumu, izin: Bool, deneme: Int) {
        guard let e = ekran(o, satir: 60), let (soru, ayrinti, secenekler) = Self.soruCikar(e) else {
            if deneme < 3 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.soruyuOku(o, izin: izin, deneme: deneme + 1) }
            }
            return
        }
        // Aynı soru için ikinci kez haber verme
        if let eski = o.soru, eski.secenekler == secenekler, eski.ayrinti == ayrinti { return }
        let s = TerminalSorusu(oturum: o.id, proje: o.proje, izin: izin, soru: soru, ayrinti: ayrinti, secenekler: secenekler)
        soruAyarla(o, s)
        onSoru?(o, s)
    }

    /// Ekranın altındaki numaralı seçim menüsünü ve üstündeki soru/ayrıntıyı çıkarır.
    /// Menü ekranın en altında değilse (geçmişte kalmışsa) nil.
    nonisolated static func soruCikar(_ ekran: String) -> (String, String, [TerminalSorusu.Secenek])? {
        guard let rx = try? NSRegularExpression(pattern: #"^(?:[❯›>]\s*)?(\d{1,2})\.\s+(.+)$"#) else { return nil }
        func secenek(_ s: String) -> TerminalSorusu.Secenek? {
            let ns = s as NSString
            guard let m = rx.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return .init(no: ns.substring(with: m.range(at: 1)), metin: ns.substring(with: m.range(at: 2)))
        }
        // Dar ekranda Claude Code uzun seçeneği alt satıra girintili sarar: o satırı seçeneğe ekle
        var satirlar: [String] = []
        var oncekiSecenek = false
        for ham in ekran.components(separatedBy: "\n") {
            let duz = ham.replacingOccurrences(of: "\u{a0}", with: " ")
            let s = duz.trimmingCharacters(in: .whitespaces)
            guard !s.isEmpty else { continue }
            let girinti = duz.prefix { $0 == " " }.count
            if secenek(s) != nil {
                satirlar.append(s); oncekiSecenek = true
            } else if oncekiSecenek, girinti >= 5, let son = satirlar.indices.last {
                satirlar[son] += " " + s
            } else {
                satirlar.append(s); oncekiSecenek = false
            }
        }
        guard let son = satirlar.lastIndex(where: { secenek($0) != nil }), son >= satirlar.count - 4 else { return nil }
        var bas = son
        while bas > 0, secenek(satirlar[bas - 1]) != nil { bas -= 1 }
        let secenekler = satirlar[bas...son].compactMap(secenek)
        // 1'den başlayıp ardışık gitmeli; yoksa sıradan bir numaralı liste olabilir
        guard secenekler.count >= 2, secenekler.enumerated().allSatisfy({ $0.element.no == "\($0.offset + 1)" }) else { return nil }

        let ayirici = CharacterSet(charactersIn: "─╌━═-─ ")
        let ust = satirlar[..<bas]
        let soru = ust.last ?? ""
        var ayrinti: [String] = []
        for s in ust.dropLast().reversed() {
            if s.unicodeScalars.allSatisfy(ayirici.contains) {
                if s.count > 20, s.hasPrefix("─") { break }   // diyaloğun üst sınırı
                continue
            }
            ayrinti.insert(s, at: 0)
            if ayrinti.count >= 10 { break }
        }
        return (soru, ayrinti.filter { !$0.hasPrefix("Tip:") }.joined(separator: "\n"), secenekler)
    }

    /// Soruyu cevaplar. Ekranda hâlâ aynı menü yoksa (terminalden cevaplanmış ya da kapanmışsa)
    /// hiçbir şey yazmaz ve false döner; yoksa giriş kutusuna yanlışlıkla rakam yazılırdı.
    /// `secim` nil ise reddeder (Esc).
    func cevapla(_ s: TerminalSorusu, secim: TerminalSorusu.Secenek?) -> Bool {
        guard let o = oturumlar.first(where: { $0.id == s.oturum }), !o.bitti,
              let e = ekran(o, satir: 60), let simdi = Self.soruCikar(e),
              simdi.2 == s.secenekler, simdi.1 == s.ayrinti else { return false }
        let tus = secim?.no ?? "\u{1b}"
        o.gorunum.send(source: o.gorunum, data: ArraySlice(Array(tus.utf8)))
        soruAyarla(o, nil)
        return true
    }

    /// Sohbetteki soru kutuları yöneticiyi izler; oturumdaki değişikliği onlara da duyur
    private func soruAyarla(_ o: TerminalOturumu, _ s: TerminalSorusu?) {
        objectWillChange.send()
        o.soru = s
    }

    /// Önceki açılıştan tmux'ta süren oturumlara yeniden bağlanır
    func geriYukle() {
        kayiplar = JSONDosya.oku(kayipDosyasi, [TerminalOturumu.Kayit].self) ?? []
        guard Tmux.kurulu else { return }
        Tmux.hazirla()
        let kayitlar = JSONDosya.oku(kayitDosyasi, [TerminalOturumu.Kayit].self) ?? []
        let canli = Tmux.oturumlar
        // tmux'ta artık olmayanlar: Mac yeniden başlamış ya da tmux kapanmış
        let yeniKayip = kayitlar.filter { k in !canli.contains(k.id) && !kayiplar.contains(where: { $0.id == k.id }) }
        if !yeniKayip.isEmpty {
            kayiplar = yeniKayip + kayiplar
            JSONDosya.yaz(kayipDosyasi, kayiplar)
            onKayip?(yeniKayip.count)
        }
        for k in kayitlar.reversed() where canli.contains(k.id) && !oturumlar.contains(where: { $0.id == k.id }) {
            let o = TerminalOturumu(id: k.id, tur: k.tur, proje: k.proje, istek: k.istek, dizin: k.dizin, baslangic: k.baslangic)
            o.durum = k.tur == .kabuk ? .calisiyor : .sirasende
            o.gorunum.processDelegate = self
            baglan(o)
            oturumlar.insert(o, at: 0)
        }
        if secili == nil { secili = oturumlar.first?.id }
        kaydet()
    }

    /// Kayıp oturumu sürdürür: Claude Code konuşmasını aynı kimlikle (--resume) açar, kabuğu aynı projede yeniden açar
    func devamEt(_ k: TerminalOturumu.Kayit) {
        unut(k)
        switch k.tur {
        case .kabuk:
            yeniKabuk(proje: k.proje)
        case .claude:
            let script = """
            printf '\\033[2mMacAsistan → Claude Code oturumu sürdürülüyor (%s)\\033[0m\\n' \(Aksiyon.tirnak(k.proje ?? "Projeler"))
            claude --resume \(k.id)
            """
            let o = TerminalOturumu(id: k.id, tur: .claude, proje: k.proje, istek: k.istek, dizin: k.dizin, baslangic: k.baslangic)
            ac(o, komut: ["/bin/zsh", "-l", "-c", script])
            o.durum = .sirasende     // yeni istek yok; kullanıcıyı bekler
        }
    }

    func unut(_ k: TerminalOturumu.Kayit) {
        kayiplar.removeAll { $0.id == k.id }
        JSONDosya.yaz(kayipDosyasi, kayiplar)
    }

    private func baglan(_ o: TerminalOturumu) {
        guard let tmux = Tmux.yol else { return }
        o.sonBaglanma = .now
        o.gorunum.startProcess(executable: tmux, args: Tmux.temel + ["attach-session", "-t", "=\(o.id)"],
                               environment: ortam, currentDirectory: o.dizin)
    }

    private func kaydet() {
        JSONDosya.yaz(kayitDosyasi, oturumlar.filter { !$0.bitti }.map(\.kayit))
    }

    // MARK: Kapatma

    func kapat(_ o: TerminalOturumu) {
        if !o.bitti {
            o.durum = .kapandi(nil)     // processTerminated yeniden bağlanmaya ya da haber vermeye kalkmasın
            if Tmux.kurulu { Tmux.kapat(o.id) }
            o.gorunum.terminate()
        }
        oturumlar.removeAll { $0.id == o.id }
        bekleyenler[o.id] = nil
        if secili == o.id { secili = oturumlar.first?.id }
        kaydet()
    }

    func kapatSecili() { if let o = seciliOturum { kapat(o) } }

    func hepsiniKapat() { for o in oturumlar { kapat(o) } }

    /// Bitmiş (kapanmış) oturumları listeden temizler
    func bitenleriTemizle() {
        for o in oturumlar where o.bitti { kapat(o) }
    }

    /// Oturumda yarıda kesilecek bir iş var mı (Claude Code çalışıyor ya da kabukta bir komut önde)
    func mesgul(_ o: TerminalOturumu) -> Bool {
        if o.bitti { return false }
        switch o.tur {
        case .claude: return o.durum == .calisiyor || o.durum == .basliyor
        case .kabuk:
            guard let k = Tmux.ondekiKomut(o.id) else { return true }
            return !Self.bosKabuklar.contains(k)
        }
    }

    /// Asistanın gördüğü kısa kimlik (session-id'nin ilk 8 karakteri)
    static func kisaId(_ o: TerminalOturumu) -> String { o.tur == .kabuk ? o.id : String(o.id.prefix(8)) }

    /// Asistanın isteğiyle kapatma. Hâlâ iş yapan oturumu yarıda kesmez.
    /// Dönüş: sohbete yazılacak kısa not
    func asistanKapat(_ kimlik: String) -> String {
        let k = kimlik.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let adaylar = k == "hepsi" ? oturumlar : oturumlar.filter { !k.isEmpty && $0.id.hasPrefix(k) }
        guard !adaylar.isEmpty else { return "⚠️ Kapatılacak terminal bulunamadı (\(kimlik))." }
        var kapanan: [String] = [], atlanan: [String] = []
        for o in adaylar {
            if mesgul(o) {
                atlanan.append(o.ad)
            } else {
                kapat(o)
                kapanan.append(o.ad)
            }
        }
        var notlar: [String] = []
        if !kapanan.isEmpty { notlar.append("🖥️ Terminal kapatıldı: \(kapanan.joined(separator: ", "))") }
        if !atlanan.isEmpty { notlar.append("⏳ Hâlâ çalıştığı için kapatmadım: \(atlanan.joined(separator: ", "))") }
        return notlar.joined(separator: "\n")
    }

    /// Sohbet bağlamı için açık oturumların özeti
    var baglamMetni: String {
        guard !oturumlar.isEmpty else { return "yok" }
        return oturumlar.map { o in
            let durum: String
            switch (o.tur, o.durum) {
            case (_, .kapandi): durum = "kapandı"
            case (.kabuk, _):
                let k = Tmux.ondekiKomut(o.id)
                durum = k.map { Self.bosKabuklar.contains($0) ? "boşta" : "çalışıyor: \($0)" } ?? "açık"
            case (.claude, .sirasende): durum = "cevap verdi, sıra kullanıcıda"
            case (.claude, _): durum = "çalışıyor"
            }
            let ne = o.tur == .kabuk ? "kabuk (zsh)" : "Claude Code · ilk istek: \(o.istek.prefix(100))"
            var satir = "- [\(Self.kisaId(o))] \(o.ad) · \(ne) · \(durum)"
            if let ekran = ekranSonu(o) {
                satir += "\n  Ekranın sonu:\n" + ekran.split(separator: "\n").map { "  | \($0)" }.joined(separator: "\n")
            }
            return satir
        }.joined(separator: "\n")
    }

    // MARK: Gösterme

    func goster() {
        // Kullanıcı Mac başında değilse (ör. telefondan iş başlattıysa) pencereyi öne fırlatma
        guard Telefon.shared.macBasinda else { return }
        AnaPencere.goster(.terminal)
        odakla()
    }

    /// Telefondan gelen tuş: kısayol adı → terminale gidecek bayt dizisi
    func tusGonder(_ o: TerminalOturumu, _ tus: String) {
        let diziler = ["esc": "\u{1b}", "ctrlc": "\u{03}", "enter": "\r", "yukari": "\u{1b}[A",
                       "asagi": "\u{1b}[B", "tab": "\t", "1": "1", "2": "2", "3": "3", "4": "4"]
        guard !o.bitti, let d = diziler[tus] else { return }
        o.gorunum.send(source: o.gorunum, data: ArraySlice(Array(d.utf8)))
    }

    func odakla() {
        guard let o = seciliOturum else { return }
        // Sekme yeni açıldıysa görünüm pencereye bir sonraki çizimde takılır
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { o.gorunum.window?.makeFirstResponder(o.gorunum) }
    }

    /// Kullanıcı şu an bu oturuma bakıyor mu (bakıyorsa bildirim gereksiz)
    func bakiliyor(_ o: TerminalOturumu) -> Bool {
        Telefon.shared.macBasinda && AnaPencere.onde && AppState.shared.sekme == .terminal && secili == o.id
    }

    /// ClaudeObserver'ın hook'lardan derlediği durumla eşitle
    func hookGuncelle(_ hook: [String: ClaudeObserver.Oturum]) {
        for o in oturumlar where o.tur == .claude && !o.bitti {
            guard let h = hook[o.id] else { continue }
            if h.calisiyor {
                o.durum = .calisiyor
            } else if o.durum == .calisiyor {
                o.durum = .sirasende
                soruAyarla(o, nil)
                o.sonYanit = h.sonYanit
                onHaber?(o, h.sonYanit ?? "")
                // Claude çalışırken onaylanmış istek varsa sırası geldi
                if var kuyruk = bekleyenler[o.id], !kuyruk.isEmpty {
                    yaz(o, kuyruk.removeFirst())
                    bekleyenler[o.id] = kuyruk.isEmpty ? nil : kuyruk
                }
            }
        }
    }

    // MARK: - LocalProcessTerminalViewDelegate

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor in
            guard let o = self.oturumlar.first(where: { $0.gorunum === source }), !o.bitti else { return }
            // tmux istemcisi düştü ama oturum sürüyor: yeniden bağlan (hızlı tekrarlarda döngüye girme)
            if Tmux.kurulu, Tmux.oturumVar(o.id), Date.now.timeIntervalSince(o.sonBaglanma) > 3 {
                self.baglan(o)
                return
            }
            let kod = exitCode.map { $0 == 0 ? "" : " (çıkış kodu \($0))" } ?? ""
            let ne = o.tur == .kabuk ? "Kabuk" : "Claude Code"
            o.gorunum.feed(text: "\r\n\u{1b}[2m[\(ne) kapandı\(kod)]\u{1b}[0m\r\n")
            let oncekiDurum = o.durum
            o.durum = .kapandi(exitCode)
            self.kaydet()
            // Cevap zaten haber verildiyse kapanış için ikinci kez rahatsız etme; düz kabuk için haber yok
            if o.tur == .claude, oncekiDurum != .sirasende { self.onHaber?(o, o.sonYanit ?? "") }
        }
    }
}

// MARK: - Görünüm

/// Ana penceredeki "Terminal" sekmesi: solda oturumlar, sağda seçili oturumun terminali
struct TerminalSekmesi: View {
    @EnvironmentObject var yonetici: TerminalYonetici

    var body: some View {
        if yonetici.oturumlar.isEmpty {
            VStack {
                ContentUnavailableView {
                    Label("Açık terminal yok", systemImage: "terminal")
                } description: {
                    Text("Bir projede kabuk açabilirsin. Sohbette ya da bir kartta \"Aksiyon Al\" dediğinde Claude Code işi de burada açılır; bitince asistan sohbete haber verir.")
                } actions: {
                    YeniTerminalMenusu().fixedSize()
                }
                if !yonetici.kayiplar.isEmpty { KayipListesi().frame(maxWidth: 460).padding(.bottom, 30) }
            }
        } else {
            oturumListesi
        }
    }

    private var oturumListesi: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text("Terminaller").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    YeniTerminalMenusu(kisa: true).fixedSize()
                }
                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 2)

                List(selection: $yonetici.secili) {
                    ForEach(yonetici.oturumlar) { o in
                        OturumSatiri(oturum: o) { yonetici.kapat(o) }.tag(o.id)
                            .contextMenu {
                                Button(o.bitti ? "Listeden kaldır" : "Durdur ve kaldır") { yonetici.kapat(o) }
                            }
                    }
                }
                .listStyle(.sidebar)

                if !yonetici.kayiplar.isEmpty { KayipListesi().padding(8) }
                if yonetici.oturumlar.contains(where: \.bitti) {
                    Button("Bitenleri temizle") { yonetici.bitenleriTemizle() }
                        .buttonStyle(.borderless).controlSize(.small).padding(8)
                }
            }
            .frame(width: 230)

            Divider()

            VStack(spacing: 0) {
                if let o = yonetici.seciliOturum { UstSerit(oturum: o) { yonetici.kapat(o) }; Divider() }
                TerminalKapsayici(gorunum: yonetici.seciliOturum?.gorunum)
                    .padding(6)
            }
            .background(SwiftUI.Color(nsColor: .textBackgroundColor))
        }
        .onChange(of: yonetici.secili) { _, _ in yonetici.odakla() }
        .onAppear { yonetici.odakla() }
    }
}

/// Mac yeniden başlarken kapanan oturumlar: Claude Code konuşması --resume ile sürdürülebilir
private struct KayipListesi: View {
    @EnvironmentObject var yonetici: TerminalYonetici

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Yeniden başlatmada kapananlar", systemImage: "bolt.horizontal.circle")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(yonetici.kayiplar, id: \.id) { k in
                HStack(spacing: 6) {
                    Image(systemName: k.tur == .kabuk ? "apple.terminal" : "terminal").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(k.proje ?? "Projeler").font(.callout)
                        if k.tur == .claude { Text(k.istek).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer()
                    Button(k.tur == .claude ? "Devam et" : "Yeniden aç") { yonetici.devamEt(k) }.controlSize(.small)
                    Button { yonetici.unut(k) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).controlSize(.small).help("Listeden kaldır")
                }
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// "Yeni terminal" menüsü: Projeler klasörü ya da bir proje
struct YeniTerminalMenusu: View {
    var kisa = false
    @State private var projeler: [String] = []

    var body: some View {
        Menu {
            Button("Projeler klasörü") { TerminalYonetici.shared.yeniKabuk(proje: nil) }
            if !projeler.isEmpty {
                Divider()
                ForEach(projeler, id: \.self) { p in Button(p) { TerminalYonetici.shared.yeniKabuk(proje: p) } }
            }
        } label: {
            if kisa { Image(systemName: "plus") } else { Label("Yeni terminal", systemImage: "plus") }
        }
        .menuStyle(.borderlessButton)
        .help("Bir proje klasöründe yeni kabuk aç (⌘T: seçili terminalin projesinde)")
        .onAppear { projeler = Self.projeAdlari() }
    }

    static func projeAdlari() -> [String] {
        let icerik = (try? FileManager.default.contentsOfDirectory(at: Paths.projeler, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return icerik.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Seçili terminalin üst şeridi: ne çalışıyor + kapatma
private struct UstSerit: View {
    @ObservedObject var oturum: TerminalOturumu
    let kapat: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: oturum.tur == .kabuk ? "apple.terminal" : "terminal").foregroundStyle(.secondary)
            Text(oturum.ad).font(.callout.weight(.semibold))
            Text(oturum.tur == .kabuk ? oturum.dizin.replacingOccurrences(of: Paths.home.path, with: "~") : oturum.istek)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button(role: oturum.bitti ? nil : .destructive, action: kapat) {
                Label(oturum.bitti ? "Kapat" : "Durdur ve kapat", systemImage: "xmark.circle")
            }
            .controlSize(.small)
            .help(oturum.bitti ? "Bu terminali listeden kaldırır" : "İçinde çalışanı sonlandırır ve terminali kapatır")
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
                Text(oturum.ad).font(.callout.weight(.semibold)).lineLimit(1)
                Spacer()
                if uzerinde {
                    Button(action: kapat) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .help(oturum.bitti ? "Listeden kaldır" : "Durdur ve kapat")
                } else {
                    Text(oturum.baslangic, style: .time).font(.caption2).foregroundStyle(.secondary)
                }
            }
            if oturum.tur == .claude {
                Text(oturum.istek).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Text(durumMetni).font(.caption2).foregroundStyle(ikon.1)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { uzerinde = $0 }
    }

    private var ikon: (String, SwiftUI.Color) {
        switch (oturum.tur, oturum.durum) {
        case (_, .kapandi(let k)): (k == 0 || k == nil ? "checkmark.circle" : "xmark.octagon", k == 0 || k == nil ? .secondary : .red)
        case (.kabuk, _): ("apple.terminal", .blue)
        case (.claude, .sirasende): ("checkmark.bubble.fill", .green)
        case (.claude, _): ("terminal.fill", .orange)
        }
    }

    private var durumMetni: String {
        switch (oturum.tur, oturum.durum) {
        case (_, .kapandi): "kapandı"
        case (.kabuk, _): "kabuk · açık"
        case (.claude, .basliyor): "Claude Code · başlıyor…"
        case (.claude, .calisiyor): "Claude Code · çalışıyor…"
        case (.claude, .sirasende): "Claude Code · sıra sende"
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
