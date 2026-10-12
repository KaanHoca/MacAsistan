import AppKit
import SwiftUI

/// ⌥Space ile açılan, Spotlight benzeri hızlı soru paneli. Ana sohbeti kullanır.
@MainActor
enum HizliPanel {
    private static var panel: KlavyePaneli?
    private static var ustKenar: CGFloat = 0

    static func degistir() {
        if let p = panel, p.isVisible { gizle() } else { goster() }
    }

    static func goster(dikte: Bool = false) {
        if panel == nil {
            let p = KlavyePaneli(contentRect: NSRect(x: 0, y: 0, width: 640, height: 120),
                                 styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                                 backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.isMovableByWindowBackground = true
            p.hidesOnDeactivate = false
            let hc = NSHostingController(rootView: HizliView().environmentObject(AppState.shared))
            hc.sizingOptions = [.preferredContentSize]
            p.contentViewController = hc
            // İçerik büyüdükçe üst kenar sabit kalsın (aşağı doğru uzasın)
            NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: p, queue: .main) { _ in
                MainActor.assumeIsolated {
                    guard let p = panel, ustKenar > 0 else { return }
                    var f = p.frame
                    if abs(f.maxY - ustKenar) > 1 { f.origin.y = ustKenar - f.height; p.setFrame(f, display: true) }
                }
            }
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { _ in
                MainActor.assumeIsolated { gizle() }
            }
            panel = p
        }
        guard let p = panel else { return }
        let ekran = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        if let e = ekran?.visibleFrame {
            ustKenar = e.maxY - e.height * 0.22
            p.setFrameOrigin(NSPoint(x: e.midX - p.frame.width / 2, y: ustKenar - p.frame.height))
        }
        p.makeKeyAndOrderFront(nil)
        // İlk açılışta görünüm henüz bildirime abone olmamış olabilir; bir sonraki turda gönder
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            NotificationCenter.default.post(name: .hizliPanelAcildi, object: nil, userInfo: ["dikte": dikte])
        }
    }

    static func gizle() {
        Dikte.shared.iptal()
        panel?.orderOut(nil)
    }
}

extension Notification.Name {
    static let hizliPanelAcildi = Notification.Name("hizliPanelAcildi")
}

/// Kenarlıksız panelin klavye girdisi alabilmesi için
final class KlavyePaneli: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) {   // Esc
        MainActor.assumeIsolated { HizliPanel.gizle() }
    }
}

struct HizliView: View {
    @EnvironmentObject var state: AppState
    @State private var metin = ""
    @State private var sorulanId: UUID?
    @FocusState private var odak: Bool
    @State private var dikteTetik = 0
    @ObservedObject private var dikte = Dikte.shared

    /// Bu panelden sorulan son sorunun cevabı
    private var cevap: SohbetMesaji? {
        guard let id = sorulanId, let i = state.sohbet.firstIndex(where: { $0.id == id }) else { return nil }
        return state.sohbet[(i + 1)...].first(where: { $0.rol == .asistan })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "sparkles").font(.title2).foregroundStyle(.tint)
                // Uzun (ör. dikte edilmiş) metin yana kaymasın, aşağı doğru sarılsın
                TextField(dikte.aktifId != nil ? "Dinliyorum…" : "MacAsistan'a sor…", text: $metin, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22))
                    .lineLimit(1...8)
                    .focused($odak)
                    .onSubmit(gonder)
                MikrofonButonu(metin: $metin, tetik: dikteTetik)
                    .font(.title3)
                if state.sohbetBekliyor { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            if sorulanId != nil {
                Divider()
                Group {
                    if let c = cevap {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(LocalizedStringKey(c.metin))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                ForEach(c.aksiyonlar ?? []) { a in
                                    AksiyonKutusu(aksiyon: a) { a in
                                        state.aksiyonBaslat(a, mesaj: c.id)
                                        HizliPanel.gizle()
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: 340)
                    } else {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Düşünüyor…").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
            }

            Divider()
            HStack(spacing: 14) {
                Text(state.simdiMetni).lineLimit(1)
                if !state.bekleyenKartlar.isEmpty {
                    Button("\(state.bekleyenKartlar.count) soru/öneri") { HizliPanel.gizle(); AnaPencere.goster(.kartlar) }
                        .buttonStyle(.link)
                }
                Spacer()
                Button("Sohbette aç") { HizliPanel.gizle(); AnaPencere.goster(.sohbet) }.buttonStyle(.link)
                Text("⌃⌥Space: konuşarak sor · esc").foregroundStyle(.tertiary)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
        }
        .frame(width: 640)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.08)))
        .onAppear { odak = true }
        .onReceive(NotificationCenter.default.publisher(for: .hizliPanelAcildi)) { n in
            // Her açılış temiz başlar: eski metin ve eski cevap yok (cevaplar Sohbet'te duruyor)
            metin = ""
            sorulanId = nil
            // Pencere anahtar olduktan sonra odakla (ilk açılışta hemen atanan odak tutmuyor)
            odak = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { odak = true }
            if n.userInfo?["dikte"] as? Bool == true { dikteTetik += 1 }
        }
    }

    private func gonder() {
        let m = metin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !m.isEmpty, !state.sohbetBekliyor else { return }
        Dikte.shared.iptal()
        metin = ""
        state.gonder(m)
        sorulanId = state.sohbet.last(where: { $0.rol == .sen })?.id
    }
}
