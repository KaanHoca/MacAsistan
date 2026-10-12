import AppKit
import ApplicationServices

/// Öndeki uygulamayı ve pencere başlığını izler; değişince bir "odak" segmentini kapatır.
final class AppObserver {
    struct Durum: Equatable {
        var uygulama: String
        var bundle: String
        var baslik: String
        var proje: String?
        var bosta: Bool
        var basladi: Date
    }

    var onOlay: ((Olay) -> Void)?
    var onDegisim: ((Durum) -> Void)?
    /// false iken (duraklatıldı) hiçbir şey okunmaz ve kaydedilmez
    var aktif: () -> Bool = { true }
    private(set) var simdi: Durum?
    private var timer: Timer?
    private let katalog: ProjectCatalog
    private let ayarlar: () -> Ayarlar
    /// Kapalı uygulamalarda son bilinen projeyi tutmak için (ör. Terminal'e geçince Xcode projesi)
    private(set) var sonProje: String?

    init(katalog: ProjectCatalog, ayarlar: @escaping () -> Ayarlar) {
        self.katalog = katalog
        self.ayarlar = ayarlar
    }

    static func erisimIzniVarMi(sor: Bool) -> Bool {
        let opt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: sor] as CFDictionary
        return AXIsProcessTrustedWithOptions(opt)
    }

    func baslat() {
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.yokla() }
        yokla()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.yokla() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.segmentiKapat() }
    }

    private func boştaSaniye() -> Double {
        let tipler: [CGEventType] = [.mouseMoved, .keyDown, .leftMouseDown, .scrollWheel]
        return tipler.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    private func pencereBasligi(pid: pid_t) -> String {
        guard AXIsProcessTrusted() else { return "" }
        let app = AXUIElementCreateApplication(pid)
        // Öndeki uygulama donmuşsa (ör. Xcode indekslerken) varsayılan ~6 sn beklemeyle bizi de dondurmasın
        AXUIElementSetMessagingTimeout(app, 0.25)
        var pencere: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &pencere) == .success,
              let p = pencere else { return "" }
        var baslik: CFTypeRef?
        AXUIElementCopyAttributeValue(p as! AXUIElement, kAXTitleAttribute as CFString, &baslik)
        return (baslik as? String) ?? ""
    }

    private func yokla() {
        guard aktif() else {
            if simdi != nil { segmentiKapat() }
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let bundle = app.bundleIdentifier ?? "?"
        // Asistanın kendi panelleri öne gelince son durumu koru (kendini izlemesin)
        if bundle == Bundle.main.bundleIdentifier { return }
        let ad = app.localizedName ?? bundle
        let bosta = boştaSaniye() > ayarlar().bostaEsigiSn
        let haric = ayarlar().haricUygulamalar.contains(bundle)

        // Hariç uygulamalarda başlık hiç okunmaz ve kaydedilmez.
        let baslik = haric ? "" : String(pencereBasligi(pid: app.processIdentifier).prefix(200))
        let proje = haric ? nil : katalog.proje(baslik: baslik)

        let yeni = Durum(uygulama: haric ? "(gizli)" : ad, bundle: haric ? "gizli" : bundle,
                         baslik: baslik, proje: proje, bosta: bosta, basladi: .now)
        if let s = simdi, s.bundle == yeni.bundle, s.baslik == yeni.baslik, s.bosta == yeni.bosta {
            return
        }
        segmentiKapat()
        simdi = yeni
        if let p = proje { sonProje = p }
        onDegisim?(yeni)
    }

    private func segmentiKapat() {
        guard let s = simdi else { return }
        let sure = Date.now.timeIntervalSince(s.basladi)
        simdi = nil
        guard sure >= 10 else { return }
        if s.bosta {
            onOlay?(Olay(ts: s.basladi, kaynak: .uygulama, tur: "bosta", sure: sure))
        } else if s.bundle != "gizli" {
            onOlay?(Olay(ts: s.basladi, kaynak: .uygulama, tur: "odak", proje: s.proje,
                         uygulama: s.uygulama, baslik: s.baslik.isEmpty ? nil : s.baslik, sure: sure))
        }
    }

    func durdur() { segmentiKapat() }
}
