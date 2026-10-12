import SwiftUI
import VisionKit

struct KokView: View {
    @EnvironmentObject var baglanti: Baglanti
    @EnvironmentObject var kilit: Kilit

    var body: some View {
        ZStack {
            if baglanti.esleme == nil {
                EslemeView()
            } else {
                AnaSekmeler()
            }
            if kilit.kilitli {
                KilitPerdesi()
            }
        }
        .alert("MacAsistan", isPresented: Binding(get: { baglanti.uyari != nil }, set: { if !$0 { baglanti.uyari = nil } })) {
            Button("Tamam") { baglanti.uyari = nil }
        } message: { Text(baglanti.uyari ?? "") }
    }
}

/// Mac'teki kenar çubuğunun karşılığı: aynı sekmeler, aynı simgeler, aynı rozetler
private struct AnaSekmeler: View {
    @EnvironmentObject var baglanti: Baglanti
    @SceneStorage("sekme") private var sekme: MobilSekme = .sohbet

    var body: some View {
        TabView(selection: $sekme) {
            ForEach(MobilSekme.allCases) { s in
                ekran(s)
                    .tabItem { Label(s.rawValue, systemImage: s.ikon) }
                    .tag(s)
                    .badge(rozet(s))
            }
        }
        .onChange(of: baglanti.acilacakTerminal) { _, id in
            if id != nil { sekme = .terminal }
        }
        .onChange(of: baglanti.sekmeIstegi) { _, s in
            if let s { sekme = s; baglanti.sekmeIstegi = nil }
        }
        #if DEBUG
        .onAppear {
            let e = ProcessInfo.processInfo.environment["MACASISTAN_SEKME"]
            if let s = e.flatMap(MobilSekme.init(rawValue:)) { sekme = s } else if e == "Ben" { sekme = .simdi }
        }
        #endif
    }

    @ViewBuilder private func ekran(_ s: MobilSekme) -> some View {
        switch s {
        case .simdi: SimdiEkrani()
        case .kartlar: SorularEkrani()
        case .sohbet: SohbetEkrani()
        case .terminal: TerminalEkrani()
        case .gorevler: GorevlerEkrani()
        }
    }

    private func rozet(_ s: MobilSekme) -> Int {
        guard let v = baglanti.veri else { return 0 }
        switch s {
        case .kartlar: return v.bekleyenKart
        case .terminal: return v.terminaller.filter { $0.durum == "izin bekliyor" || $0.durum == "sıra sende" }.count
        case .gorevler: return v.gorevler.filter { !$0.tamam(bugun: v.bugun) }.count
        default: return 0
        }
    }
}

private struct KilitPerdesi: View {
    @EnvironmentObject var kilit: Kilit

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("MacAsistan kilitli").font(.headline)
            Button("Kilidi aç") { kilit.ac() }.buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
    }
}

// MARK: - Eşleme

struct EslemeView: View {
    @EnvironmentObject var baglanti: Baglanti
    @State private var tara = false
    @State private var elle = ""
    @State private var hata: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Mac'te MacAsistan → Ben → iPhone → **iPhone'u eşle** de ve çıkan QR kodu tara. İki cihazda da Tailscale açık ve aynı hesapla giriş yapılmış olmalı.")
                        .font(.callout)
                }
                Section {
                    Button { tara = true } label: { Label("QR kodu tara", systemImage: "qrcode.viewfinder") }
                        .disabled(!(DataScannerViewController.isSupported && DataScannerViewController.isAvailable))
                }
                Section("Ya da kodu yapıştır") {
                    TextField("{\"host\": …}", text: $elle, axis: .vertical).font(.caption.monospaced())
                    Button("Eşle") { coz(elle) }.disabled(elle.isEmpty)
                }
                if let hata { Section { Text(hata).foregroundStyle(.red) } }
            }
            .navigationTitle("MacAsistan")
            .sheet(isPresented: $tara) {
                QRTarayici { metin in
                    tara = false
                    coz(metin)
                }
                .ignoresSafeArea()
            }
        }
    }

    private func coz(_ metin: String) {
        guard let b = try? JSONDecoder().decode(EslemeBilgisi.self, from: Data(metin.utf8)), !b.token.isEmpty else {
            hata = "Bu bir MacAsistan eşleme kodu değil."
            return
        }
        hata = nil
        baglanti.esle(b)
    }
}

/// VisionKit ile QR tarayıcı; ilk geçerli kodda kapanır
struct QRTarayici: UIViewControllerRepresentable {
    let bulundu: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let v = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                          qualityLevel: .balanced, isHighlightingEnabled: true)
        v.delegate = context.coordinator
        try? v.startScanning()
        return v
    }

    func updateUIViewController(_ v: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Koordinator { Koordinator(bulundu: bulundu) }

    final class Koordinator: NSObject, DataScannerViewControllerDelegate {
        let bulundu: (String) -> Void
        private var bitti = false
        init(bulundu: @escaping (String) -> Void) { self.bulundu = bulundu }

        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !bitti else { return }
            for case let .barcode(b) in items {
                if let metin = b.payloadStringValue, metin.contains("\"token\"") {
                    bitti = true
                    s.stopScanning()
                    bulundu(metin)
                    return
                }
            }
        }
    }
}
