import SwiftUI
import SwiftTerm

/// Mac'teki terminalin canlı kopyası: tmux'un çıktısı bayt bayt akar, klavye doğrudan terminale yazar.
/// SwiftTerm'in klavye çubuğunda Esc, Ctrl, Tab ve ok tuşları hazır gelir.
struct CanliTerminal: UIViewRepresentable {
    @EnvironmentObject var baglanti: Baglanti
    let terminalId: String
    let yaziBoyu: CGFloat
    /// Mac canlı yayını başlatamadıysa (ör. tmux yok) üst görünüm ekran görüntüsü kipine döner
    var basarisiz: (String) -> Void
    /// Klavyeyi açıp kapatmak için tetik (değiştikçe)
    var klavyeTetik: Int

    func makeUIView(context: Context) -> TerminalView {
        let t = TerminalView(frame: .zero, font: UIFont.monospacedSystemFont(ofSize: yaziBoyu, weight: .regular))
        t.terminalDelegate = context.coordinator
        t.nativeBackgroundColor = .black
        t.nativeForegroundColor = UIColor(white: 0.92, alpha: 1)
        // TerminalView bir kaydırma görünümü: iOS onu gezinme çubuğunun altına uzatıp üst satırları gizliyordu
        t.contentInsetAdjustmentBehavior = .never
        context.coordinator.gorunum = t
        baglanti.canliDinle(terminalId, veri: { [weak t] baytlar in t?.feed(byteArray: baytlar) },
                            bitti: { [weak c = context.coordinator] in c?.yayinBitti() })
        return t
    }

    func updateUIView(_ t: TerminalView, context: Context) {
        let k = context.coordinator
        if t.font.pointSize != yaziBoyu {
            t.font = UIFont.monospacedSystemFont(ofSize: yaziBoyu, weight: .regular)
        }
        if k.klavyeTetik != klavyeTetik {
            k.klavyeTetik = klavyeTetik
            if t.isFirstResponder { t.resignFirstResponder() } else { t.becomeFirstResponder() }
        }
        // Bağlantı yeniden kurulunca yayını baştan başlat (tmux bağlanınca ekranı tümüyle yeniden çizer)
        if baglanti.durum == .bagli, !k.basladi, let boyut = k.boyut {
            k.baslat(boyut)
        }
        if baglanti.durum != .bagli { k.basladi = false }
    }

    static func dismantleUIView(_ t: TerminalView, coordinator: Koordinator) {
        coordinator.birak()
    }

    func makeCoordinator() -> Koordinator { Koordinator(self) }

    final class Koordinator: NSObject, TerminalViewDelegate {
        var ust: CanliTerminal
        weak var gorunum: TerminalView?
        var basladi = false
        var boyut: (Int, Int)?
        var klavyeTetik = 0

        init(_ ust: CanliTerminal) {
            self.ust = ust
            self.klavyeTetik = ust.klavyeTetik
        }

        @MainActor func baslat(_ b: (Int, Int)) {
            basladi = true
            Task { @MainActor in
                let y = await ust.baglanti.sor(UzakIstek(tip: .canliBaslat, terminalId: ust.terminalId, sutun: b.0, satir: b.1))
                if y?.tip == .hata { ust.basarisiz(y?.mesaj ?? "Canlı terminal açılamadı") }
                else if y == nil { basladi = false }    // bağlantı koptu; yeniden kurulunca denenir
            }
        }

        @MainActor func birak() { ust.baglanti.canliBirak(ust.terminalId) }

        @MainActor func yayinBitti() {
            basladi = false
            gorunum?.feed(text: "\r\n\u{1b}[2m[Terminal kapandı]\u{1b}[0m\r\n")
        }

        // MARK: TerminalViewDelegate

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            MainActor.assumeIsolated {
                boyut = (newCols, newRows)
                if basladi {
                    ust.baglanti.yap(UzakIstek(tip: .canliBoyut, terminalId: ust.terminalId, sutun: newCols, satir: newRows),
                                     tekrarla: false)
                } else if ust.baglanti.durum == .bagli {
                    baslat((newCols, newRows))
                }
            }
        }

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            MainActor.assumeIsolated { ust.baglanti.canliYaz(ust.terminalId, data) }
        }

        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func scrolled(source: TerminalView, position: Double) {}
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            if let u = URL(string: link) { UIApplication.shared.open(u) }
        }
        func clipboardCopy(source: TerminalView, content: Data) {
            if let s = String(data: content, encoding: .utf8) { UIPasteboard.general.string = s }
        }
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}
