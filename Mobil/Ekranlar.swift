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
                SohbetEkrani()
            }
            if kilit.kilitli {
                KilitPerdesi()
            }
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

// MARK: - Sohbet

struct SohbetEkrani: View {
    @EnvironmentObject var baglanti: Baglanti
    @State private var metin = ""
    @State private var terminaller = false
    @FocusState private var odak: Bool

    private var mesajlar: [SohbetMesaji] { baglanti.veri?.sohbet ?? [] }
    private var bekliyor: Bool { baglanti.veri?.sohbetBekliyor ?? false }
    private var bagli: Bool { baglanti.durum == .bagli }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                durumSeridi
                ScrollViewReader { kaydir in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(mesajlar) { m in MobilBalon(mesaj: m).id(m.id) }
                            if bekliyor {
                                HStack(spacing: 6) { ProgressView(); Text("Düşünüyor…").foregroundStyle(.secondary) }
                                    .id("bekliyor")
                            }
                        }
                        .padding(12)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: mesajlar.last?.id) { _, id in
                        withAnimation { kaydir.scrollTo(bekliyor ? "bekliyor" : id as AnyHashable?, anchor: .bottom) }
                    }
                    .onAppear { kaydir.scrollTo(mesajlar.last?.id, anchor: .bottom) }
                }
                Divider()
                girisCubugu
            }
            .navigationTitle(baglanti.veri?.macAdi ?? baglanti.esleme?.macAdi ?? "MacAsistan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { terminaller = true } label: {
                        Label("Terminaller", systemImage: "terminal")
                    }
                    .overlay(alignment: .topTrailing) {
                        let n = baglanti.veri?.terminaller.filter { $0.durum != "kapandı" }.count ?? 0
                        if n > 0 {
                            Text("\(n)").font(.caption2.bold()).padding(3).background(.orange, in: Circle()).offset(x: 8, y: -6)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Yeniden bağlan") { baglanti.kes(); baglanti.baglan() }
                        Button("Eşlemeyi kaldır", role: .destructive) { baglanti.eslemeyiSil() }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .sheet(isPresented: $terminaller) { TerminalListesi() }
            .alert("MacAsistan", isPresented: Binding(get: { baglanti.uyari != nil }, set: { if !$0 { baglanti.uyari = nil } })) {
                Button("Tamam") { baglanti.uyari = nil }
            } message: { Text(baglanti.uyari ?? "") }
        }
    }

    @ViewBuilder private var durumSeridi: some View {
        switch baglanti.durum {
        case .bagli: EmptyView()
        case .baglaniyor:
            Label("Mac'e bağlanıyor…", systemImage: "antenna.radiowaves.left.and.right")
                .font(.caption).frame(maxWidth: .infinity).padding(6).background(.yellow.opacity(0.2))
        case .kopuk(let neden):
            Label(neden, systemImage: "wifi.exclamationmark")
                .font(.caption).frame(maxWidth: .infinity).padding(6).background(.red.opacity(0.15))
        case .eslenmedi: EmptyView()
        }
    }

    private var girisCubugu: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Mac'teki asistana yaz…", text: $metin, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
                .focused($odak)
            Button {
                let m = metin.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !m.isEmpty else { return }
                baglanti.sohbetGonder(m)
                metin = ""
            } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
            .disabled(!bagli || bekliyor || metin.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(10)
    }
}

struct MobilBalon: View {
    @EnvironmentObject var baglanti: Baglanti
    let mesaj: SohbetMesaji

    var body: some View {
        HStack {
            if mesaj.rol == .sen { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 8) {
                Text(Self.markdown(mesaj.metin)).textSelection(.enabled)
                ForEach(mesaj.aksiyonlar ?? []) { a in aksiyonKutusu(a) }
                if let s = mesaj.terminalSorusu { soruKutusu(s) }
            }
            .padding(10)
            .background(mesaj.rol == .sen ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 14))
            if mesaj.rol == .asistan { Spacer(minLength: 40) }
        }
    }

    static func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    private func aksiyonKutusu(_ a: AksiyonOnerisi) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label((a.kabuk == true ? "Komut" : "Claude Code") + (a.proje.map { " · \($0)" } ?? ""),
                  systemImage: a.kabuk == true ? "apple.terminal" : "terminal")
                .font(.caption.bold()).foregroundStyle(.orange)
            Text(a.istek).font(a.kabuk == true ? .callout.monospaced() : .callout)
            if a.baslatildi != nil {
                Label(a.sonuc ?? "Başlatıldı", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
            } else {
                Button { baglanti.aksiyonAl(mesaj: mesaj.id, aksiyon: a.id) } label: {
                    Label(a.kabuk == true ? "Onayla ve çalıştır" : "Onayla ve başlat", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent).tint(.orange).controlSize(.small)
                .disabled(baglanti.durum != .bagli)
            }
        }
        .padding(8)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func soruKutusu(_ s: TerminalSorusu) -> some View {
        let bekliyor = baglanti.veri?.terminaller.first { $0.id == s.oturum }?.durum == "izin bekliyor"
        return VStack(alignment: .leading, spacing: 6) {
            if !s.ayrinti.isEmpty {
                Text(s.ayrinti).font(.caption.monospaced()).padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
            }
            Text(s.soru).font(.callout.weight(.medium))
            if let c = s.cevap {
                Label(c == "geçersiz" ? "Gönderilmedi: soru artık ekranda yoktu" : "Cevap: \(c)",
                      systemImage: c == "geçersiz" ? "exclamationmark.triangle" : "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(c == "geçersiz" ? .orange : .green)
            } else if bekliyor {
                ForEach(s.secenekler, id: \.self) { sec in
                    Button { baglanti.cevapla(soru: s.id, secimNo: sec.no) } label: {
                        Text("\(sec.no). \(sec.metin)").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered).controlSize(.small).tint(sec.no == "1" ? .orange : nil)
                }
                Button("Reddet", role: .destructive) { baglanti.cevapla(soru: s.id, secimNo: nil) }
                    .controlSize(.small)
            } else {
                Text("Bu soru artık beklemiyor.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .disabled(baglanti.durum != .bagli)
    }
}

struct TerminalListesi: View {
    @EnvironmentObject var baglanti: Baglanti
    @Environment(\.dismiss) private var kapat

    var body: some View {
        NavigationStack {
            List(baglanti.veri?.terminaller ?? []) { t in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Image(systemName: t.kabuk ? "apple.terminal" : "terminal")
                        Text(t.ad).font(.headline)
                        Spacer()
                        Text(t.durum).font(.caption)
                            .foregroundStyle(t.durum == "izin bekliyor" ? .orange : t.durum == "çalışıyor" ? .blue : .secondary)
                    }
                    if !t.istek.isEmpty { Text(t.istek).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }
            }
            .overlay {
                if (baglanti.veri?.terminaller ?? []).isEmpty {
                    ContentUnavailableView("Açık terminal yok", systemImage: "terminal")
                }
            }
            .navigationTitle("Terminaller")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Kapat") { kapat() } }
        }
    }
}
