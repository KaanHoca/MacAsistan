import Foundation
import SwiftTerm

/// Telefonun canlı izlediği terminal: aynı tmux oturumuna ikinci bir istemci olarak bağlanır.
/// tmux çıktısını bayt bayt telefona iletir, telefondan gelen tuşları yazar. Mac'teki pencere etkilenmez
/// (tmux en son yazan istemcinin boyutunu kullanır; Mac'e dönüp yazınca pencere eski boyutuna döner).
final class CanliYayin: LocalProcessDelegate {
    let terminalId: String
    private var surec: LocalProcess?
    private var boyut: winsize
    var veriGeldi: ((ArraySlice<UInt8>) -> Void)?
    var bitti: (() -> Void)?

    init?(terminalId: String, sutun: Int, satir: Int) {
        guard let tmux = Tmux.yol else { return nil }
        self.terminalId = terminalId
        boyut = winsize(ws_row: UInt16(max(satir, 5)), ws_col: UInt16(max(sutun, 20)), ws_xpixel: 0, ws_ypixel: 0)
        let s = LocalProcess(delegate: self, dispatchQueue: .main)
        surec = s
        var env = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        env.append("COLORTERM=truecolor")
        env.append("LANG=tr_TR.UTF-8")
        s.startProcess(executable: tmux, args: Tmux.temel + ["attach-session", "-t", "=\(terminalId)"], environment: env)
    }

    func yaz(_ baytlar: ArraySlice<UInt8>) { surec?.send(data: baytlar) }

    func boyutla(sutun: Int, satir: Int) {
        guard let s = surec else { return }
        boyut = winsize(ws_row: UInt16(max(satir, 5)), ws_col: UInt16(max(sutun, 20)), ws_xpixel: 0, ws_ypixel: 0)
        _ = PseudoTerminalHelpers.setWinSize(masterPtyDescriptor: s.childfd, windowSize: &boyut)
    }

    func bitir() {
        veriGeldi = nil
        surec?.terminate()
        surec = nil
    }

    // MARK: LocalProcessDelegate (ana kuyrukta çağrılır)

    func processTerminated(_ source: LocalProcess, exitCode: Int32?) { bitti?() }
    func dataReceived(slice: ArraySlice<UInt8>) { veriGeldi?(slice) }
    func getWindowSize() -> winsize { boyut }
}
