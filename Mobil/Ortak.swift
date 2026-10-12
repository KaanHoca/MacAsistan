import SwiftUI

// MARK: - Biçimlendirme

enum MTarih {
    private static let tr = Locale(identifier: "tr_TR")
    static func saat(_ d: Date) -> String { d.formatted(.dateTime.hour().minute().locale(tr)) }
    static func gunSaat(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? saat(d) : d.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(tr))
    }
    static func uzun(_ d: Date) -> String { d.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute().locale(tr)) }
    static func sure(_ dk: Int) -> String { dk >= 60 ? "\(dk / 60) sa \(dk % 60) dk" : "\(dk) dk" }
}

extension Gorev {
    /// Günlük tekrarlı işler yalnız bugün (Mac'in tarihine göre) tamamlandıysa tamam sayılır
    func tamam(bugun: String) -> Bool { tekrar == "gunluk" ? tamamTarih == bugun : tamam }
}

func markdown(_ s: String) -> AttributedString {
    (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
}

// MARK: - Kutular

/// Mac'teki GroupBox karşılığı: başlıklı, yuvarlak köşeli kart
struct Kutu<Icerik: View>: View {
    var baslik: String?
    var ikon: String?
    @ViewBuilder var icerik: Icerik

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let baslik {
                if let ikon { Label(baslik, systemImage: ikon).font(.footnote.weight(.semibold)).foregroundStyle(.secondary) }
                else { Text(baslik).font(.footnote.weight(.semibold)).foregroundStyle(.secondary) }
            }
            icerik
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Bağlantı kopuksa ya da kuruluyorsa her ekranın üstünde görünen şerit
struct DurumSeridi: View {
    @EnvironmentObject var baglanti: Baglanti

    var body: some View {
        VStack(spacing: 0) {
            switch baglanti.durum {
            case .bagli, .eslenmedi: EmptyView()
            case .baglaniyor:
                Label("Mac'e bağlanıyor…", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.caption).frame(maxWidth: .infinity).padding(6).background(.yellow.opacity(0.25))
            case .kopuk(let neden):
                Button { baglanti.kes(); baglanti.baglan() } label: {
                    VStack(spacing: 2) {
                        Label(neden, systemImage: "wifi.exclamationmark")
                        Text(sonGorulmeMetni + " · Dokun: yeniden dene").foregroundStyle(.secondary)
                    }
                    .font(.caption).frame(maxWidth: .infinity).padding(6)
                }
                .buttonStyle(.plain)
                .background(.red.opacity(0.18))
            }
            if !baglanti.gidenler.isEmpty {
                Label("\(baglanti.gidenler.count) işlem Mac'e ulaşınca gönderilecek", systemImage: "tray.and.arrow.up")
                    .font(.caption).frame(maxWidth: .infinity).padding(5).background(.orange.opacity(0.2))
            }
        }
    }

    private var sonGorulmeMetni: String {
        guard let s = baglanti.sonGorulme else { return "Mac henüz hiç görülmedi" }
        let gecen = Date.now.timeIntervalSince(s)
        if gecen < 90 { return "Mac az önce görüldü" }
        return "Mac en son \(MTarih.gunSaat(s))'de görüldü (uykuda, kapalı ya da çevrimdışı olabilir)"
    }
}

extension View {
    /// Her sekmenin ortak çerçevesi: bağlantı şeridi + hata uyarısı
    func mobilCerceve() -> some View { modifier(MobilCerceve()) }
}

private struct MobilCerceve: ViewModifier {
    @EnvironmentObject var baglanti: Baglanti
    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) { DurumSeridi() }
            .alert("MacAsistan", isPresented: Binding(get: { baglanti.uyari != nil }, set: { if !$0 { baglanti.uyari = nil } })) {
                Button("Tamam") { baglanti.uyari = nil }
            } message: { Text(baglanti.uyari ?? "") }
    }
}

// MARK: - Mesaj balonu

struct MobilBalon: View {
    @EnvironmentObject var baglanti: Baglanti
    let mesaj: SohbetMesaji
    /// Kart konuşmasındaysa aksiyon o kartın bağlamında başlatılır
    var kart: UUID? = nil

    var body: some View {
        HStack(alignment: .top) {
            if mesaj.rol == .sen { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 8) {
                Text(markdown(mesaj.metin)).textSelection(.enabled)
                ForEach(mesaj.aksiyonlar ?? []) { a in AksiyonKutusu(aksiyon: a, mesaj: mesaj.id, kart: kart) }
                if let s = mesaj.terminalSorusu { SoruKutusu(soru: s) }
            }
            .padding(10)
            .background(mesaj.rol == .sen ? Color.accentColor.opacity(0.22) : Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 14))
            if mesaj.rol == .asistan { Spacer(minLength: 40) }
        }
    }
}

/// Asistanın önerdiği Claude Code işi ya da kabuk komutu
struct AksiyonKutusu: View {
    @EnvironmentObject var baglanti: Baglanti
    let aksiyon: AksiyonOnerisi
    let mesaj: UUID
    var kart: UUID? = nil

    private var kabuk: Bool { aksiyon.kabuk == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label((kabuk ? "Komut" : "Claude Code") + (aksiyon.proje.map { " · \($0)" } ?? ""),
                  systemImage: kabuk ? "apple.terminal" : "terminal")
                .font(.caption.bold()).foregroundStyle(.orange)
            Text(aksiyon.istek).font(kabuk ? .callout.monospaced() : .callout)
            if let t = aksiyon.baslatildi {
                Label("\(aksiyon.sonuc ?? "Başlatıldı") · \(MTarih.saat(t))", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(.green)
            } else {
                Button { baglanti.aksiyonAl(mesaj: mesaj, aksiyon: aksiyon.id, kart: kart) } label: {
                    Label(kabuk ? "Onayla ve çalıştır" : "Aksiyon Al", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent).tint(.orange).controlSize(.small)
                .disabled(baglanti.durum != .bagli)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.orange.opacity(0.3)))
    }
}

/// Terminaldeki Claude Code'un izin sorusu
struct SoruKutusu: View {
    @EnvironmentObject var baglanti: Baglanti
    let soru: TerminalSorusu

    private var bekliyor: Bool {
        baglanti.veri?.terminaller.first { $0.id == soru.oturum }?.durum == "izin bekliyor"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !soru.ayrinti.isEmpty {
                Text(soru.ayrinti).font(.caption.monospaced()).padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 6))
            }
            Text(soru.soru).font(.callout.weight(.medium))
            if let c = soru.cevap {
                Label(c == "geçersiz" ? "Gönderilmedi: soru artık ekranda yoktu" : "Cevap: \(c)",
                      systemImage: c == "geçersiz" ? "exclamationmark.triangle" : "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(c == "geçersiz" ? .orange : .green)
            } else if bekliyor {
                ForEach(soru.secenekler, id: \.self) { s in
                    Button { baglanti.cevapla(soru: soru.id, secimNo: s.no) } label: {
                        Text("\(s.no). \(s.metin)").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered).controlSize(.small).tint(s.no == "1" ? .orange : nil)
                }
                Button("Reddet (Esc)", role: .destructive) { baglanti.cevapla(soru: soru.id, secimNo: nil) }
                    .controlSize(.small)
            } else {
                Text("Bu soru artık beklemiyor.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.blue.opacity(0.3)))
        .disabled(baglanti.durum != .bagli)
    }
}

/// Mac sekmeleriyle aynı adlar ve simgeler. iPhone sekme çubuğu 5'ten fazlasını "Daha Fazla"ya
/// sakladığı için "Ben" sekme değil, Şimdi ekranının sol üstündeki profil düğmesi.
enum MobilSekme: String, CaseIterable, Identifiable {
    case simdi = "Şimdi", kartlar = "Sorular", sohbet = "Sohbet", terminal = "Terminal", gorevler = "Yapılacaklar"
    var id: String { rawValue }
    var ikon: String {
        switch self {
        case .simdi: "waveform.path.ecg"
        case .kartlar: "questionmark.bubble"
        case .sohbet: "bubble.left.and.bubble.right"
        case .terminal: "terminal"
        case .gorevler: "checklist"
        }
    }
}
