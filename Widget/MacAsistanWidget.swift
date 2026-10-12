import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Zaman çizelgesi

struct Entry: TimelineEntry {
    let date: Date
    let snap: WidgetSnapshot
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, snap: .ornek) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snap: context.isPreview ? .ornek : (SharedStore.load() ?? .ornek)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = Entry(date: .now, snap: SharedStore.load() ?? WidgetSnapshot())
        // Uygulama durum değişince zaten yeniler; bu yalnız yedek.
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(15 * 60))))
    }
}

extension WidgetSnapshot {
    static var ornek: WidgetSnapshot {
        var s = WidgetSnapshot()
        s.simdi = "Xcode · Earmonia"
        s.simdiBaslangic = .now.addingTimeInterval(-25 * 60)
        s.claudeOturum = 1
        s.sonIstek = "Earmonia: Tersane düğmesini dükkânın altına al"
        s.asistanNotu = "Bugün gemi süslerine odaklandın."
        s.bekleyen = 3
        s.ustKart = .init(id: "1", tur: "oneri", baslik: "Earmonia: 167 commit push edilmemiş", proje: "Earmonia")
        s.gorevler = [.init(id: "a", baslik: "Akoria review'a bak", saat: "15:00"), .init(id: "b", baslik: "Fatura kes")]
        s.bugunProjeler = [.init(ad: "Earmonia", dakika: 140), .init(ad: "fabrika", dakika: 55)]
        s.beyin = .iyi
        s.bekciAcil = 2
        return s
    }
}

// MARK: - Etkileşimler (uygulamayı açmadan)

/// Komutu uygulamaya iletir; widget anında güncellensin diye anlık durumu da iyimser şekilde düzeltir.
private func komut(_ k: WidgetKomutu, iyimser: (inout WidgetSnapshot) -> Void) {
    SharedStore.komutGonder(k)
    if var s = SharedStore.load() {
        iyimser(&s)
        SharedStore.save(s)
    }
}

struct GorevDegistirIntent: AppIntent {
    static var title: LocalizedStringResource = "Görevi işaretle"
    @Parameter(title: "Görev") var id: String
    init() {}
    init(id: String) { self.id = id }
    func perform() async throws -> some IntentResult {
        komut(.init(tur: .gorevDegistir, id: id)) { s in
            if let i = s.gorevler.firstIndex(where: { $0.id == id }) { s.gorevler[i].tamam.toggle() }
        }
        return .result()
    }
}

struct KartYaptimIntent: AppIntent {
    static var title: LocalizedStringResource = "Kartı yaptım olarak kapat"
    @Parameter(title: "Kart") var id: String
    init() {}
    init(id: String) { self.id = id }
    func perform() async throws -> some IntentResult {
        komut(.init(tur: .kartYaptim, id: id)) { s in
            s.ustKart = nil
            s.bekleyen = max(s.bekleyen - 1, 0)
        }
        return .result()
    }
}

struct KartErteleIntent: AppIntent {
    static var title: LocalizedStringResource = "Kartı yarına ertele"
    @Parameter(title: "Kart") var id: String
    init() {}
    init(id: String) { self.id = id }
    func perform() async throws -> some IntentResult {
        komut(.init(tur: .kartErtele, id: id)) { s in
            s.ustKart = nil
            s.bekleyen = max(s.bekleyen - 1, 0)
        }
        return .result()
    }
}

struct DuraklatIntent: AppIntent {
    static var title: LocalizedStringResource = "Gözlemi duraklat"
    @Parameter(title: "Dakika") var dakika: Int
    init() {}
    init(dakika: Int) { self.dakika = dakika }
    func perform() async throws -> some IntentResult {
        komut(.init(tur: .duraklat, dakika: dakika)) { s in s.duraklatildi = .now.addingTimeInterval(Double(dakika) * 60) }
        return .result()
    }
}

struct DevamIntent: AppIntent {
    static var title: LocalizedStringResource = "Gözleme devam et"
    func perform() async throws -> some IntentResult {
        komut(.init(tur: .devam)) { s in s.duraklatildi = nil }
        return .result()
    }
}

// MARK: - Görünümler

struct MacAsistanWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var s: WidgetSnapshot { entry.snap }
    var duraklatildi: Bool { (s.duraklatildi ?? .distantPast) > entry.date }

    var body: some View {
        switch family {
        case .systemSmall: small
        case .systemLarge: large
        case .systemExtraLarge: extraLarge
        default: medium
        }
    }

    // MARK: Boyutlar

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            ustBar(kompakt: true)
            simdiBlok(baslikFont: .headline)
            Spacer(minLength: 0)
            if !duraklatildi {
                if let g = s.siradakiSaatli { gorevSatiri(g, font: .caption) }
                else if let not = s.asistanNotu { Text(not).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
            }
            HStack(spacing: 6) {
                konusButonu(kisa: true)
                duraklatButonu
            }
        }
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 6) {
            ustBar(kompakt: false)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    simdiBlok(baslikFont: .subheadline.weight(.semibold))
                    if !duraklatildi, let not = s.asistanNotu {
                        Text(not).font(.caption).lineLimit(3).minimumScaleFactor(0.85)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !s.gorevler.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(s.gorevler.prefix(3)) { g in gorevSatiri(g, font: .caption) }
                    }
                    .frame(width: 140, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
            altButonlar
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 9) {
            ustBar(kompakt: false)
            simdiBlok(baslikFont: .title3.weight(.semibold))
            if !duraklatildi {
                if let not = s.asistanNotu { notKutusu(not) }
                if let k = s.ustKart { kartKutusu(k) }
                gorevBolumu(limit: 4)
                projeCubuklari(limit: 3)
            }
            Spacer(minLength: 0)
            altButonlar
        }
    }

    private var extraLarge: some View {
        VStack(alignment: .leading, spacing: 10) {
            ustBar(kompakt: false)
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    simdiBlok(baslikFont: .title2.weight(.semibold))
                    if !duraklatildi {
                        if let not = s.asistanNotu { notKutusu(not) }
                        if let istek = s.sonIstek {
                            Label(istek, systemImage: "terminal").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        projeCubuklari(limit: 6)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 10) {
                    if let k = s.ustKart { kartKutusu(k) }
                    gorevBolumu(limit: 7)
                    if s.bekciAcil > 0 {
                        Label("Proje bekçisi: \(s.bekciAcil) acil bulgu", systemImage: "shield.lefthalf.filled")
                            .font(.caption.weight(.medium)).foregroundStyle(.red)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            altButonlar
        }
    }

    // MARK: Parçalar

    private func ustBar(kompakt: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles").foregroundStyle(.tint)
            if !kompakt { Text("MacAsistan").font(.caption.weight(.semibold)) }
            beyinNoktasi
            Spacer(minLength: 0)
            if s.bekciAcil > 0 && !kompakt {
                Label("\(s.bekciAcil)", systemImage: "shield.lefthalf.filled")
                    .font(.caption2.weight(.medium)).foregroundStyle(.red)
            }
            if s.claudeOturum > 0 {
                Label("\(s.claudeOturum)", systemImage: "terminal.fill")
                    .font(.caption2.weight(.medium)).foregroundStyle(.orange)
            }
            if s.bekleyen > 0 {
                Label("\(s.bekleyen)", systemImage: "questionmark.bubble.fill")
                    .font(.caption2.weight(.medium)).foregroundStyle(.orange)
            }
        }
        .labelStyle(.titleAndIcon)
    }

    private var beyinNoktasi: some View {
        let renk: Color = switch s.beyin {
        case .iyi: .green
        case .uyari: .orange
        case .hata: .red
        case .bilinmiyor: .gray
        }
        return HStack(spacing: 3) {
            Circle().fill(renk).frame(width: 6, height: 6)
            if s.beyin == .hata || s.beyin == .uyari {
                Text(s.beyinNotu ?? "Beyin sorunu").font(.system(size: 9, weight: .medium)).foregroundStyle(renk).lineLimit(1)
            }
        }
        .help(s.beyinNotu ?? "")
    }

    @ViewBuilder
    private func simdiBlok(baslikFont: Font) -> some View {
        if duraklatildi, let bitis = s.duraklatildi {
            VStack(alignment: .leading, spacing: 4) {
                Label("Duraklatıldı", systemImage: "pause.circle.fill").font(baslikFont).foregroundStyle(.orange)
                Text("\(bitis, style: .time) saatine kadar gözlem yok").font(.caption).foregroundStyle(.secondary)
                Button(intent: DevamIntent()) {
                    Label("Devam et", systemImage: "play.fill").font(.caption.weight(.semibold))
                }
                .tint(.orange)
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("ŞU AN").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                Text(s.simdi).font(baslikFont).lineLimit(2).minimumScaleFactor(0.75)
                if let b = s.simdiBaslangic {
                    Text(b, style: .relative).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }

    private func notKutusu(_ not: String) -> some View {
        Text(not).font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func kartKutusu(_ k: WidgetSnapshot.KartOzet) -> some View {
        let (ikon, renk, etiket): (String, Color, String) = switch k.tur {
        case "soru": ("questionmark.bubble", .orange, "SORU")
        case "gorev": ("checklist", .blue, "YAPILACAK")
        case "bilgi": ("text.bubble", .teal, "NOT")
        default: ("lightbulb", .purple, "ÖNERİ")
        }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(etiket, systemImage: ikon).font(.system(size: 9, weight: .bold)).foregroundStyle(renk)
                if let p = k.proje { Text(p).font(.system(size: 9)).foregroundStyle(.secondary) }
                Spacer()
                if s.bekleyen > 1 { Text("+\(s.bekleyen - 1)").font(.system(size: 9)).foregroundStyle(.secondary) }
            }
            Text(k.baslik).font(.caption.weight(.medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if k.tur == "soru" {
                    Link(destination: URL(string: "macasistan://sorular")!) {
                        Text("Cevapla").font(.caption2.weight(.semibold))
                    }
                } else {
                    Button(intent: KartYaptimIntent(id: k.id)) {
                        Label("Yaptım", systemImage: "checkmark").font(.caption2.weight(.semibold))
                    }
                    .tint(.green)
                }
                Button(intent: KartErteleIntent(id: k.id)) {
                    Label("Yarın", systemImage: "clock.arrow.circlepath").font(.caption2)
                }
                Spacer(minLength: 0)
                Link(destination: URL(string: "macasistan://sorular")!) {
                    Text("Aç").font(.caption2)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(8)
        .background(renk.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func gorevSatiri(_ g: WidgetSnapshot.GorevOzet, font: Font) -> some View {
        Button(intent: GorevDegistirIntent(id: g.id)) {
            HStack(spacing: 5) {
                Image(systemName: g.tamam ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(g.tamam ? Color.green : Color.secondary)
                Text(g.baslik).strikethrough(g.tamam).lineLimit(1)
                if let saat = g.saat {
                    Text(saat).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .font(font)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func gorevBolumu(limit: Int) -> some View {
        if !s.gorevler.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("YAPILACAKLAR").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                ForEach(s.gorevler.prefix(limit)) { g in gorevSatiri(g, font: .caption) }
            }
        }
    }

    @ViewBuilder
    private func projeCubuklari(limit: Int) -> some View {
        if !s.bugunProjeler.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("BUGÜN").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                let enCok = max(s.bugunProjeler.map(\.dakika).max() ?? 1, 1)
                ForEach(s.bugunProjeler.prefix(limit), id: \.self) { p in
                    HStack {
                        Text(p.ad).font(.caption).frame(width: 90, alignment: .leading).lineLimit(1)
                        GeometryReader { g in
                            Capsule().fill(.tint.opacity(0.5))
                                .frame(width: max(4, g.size.width * CGFloat(p.dakika) / CGFloat(enCok)))
                        }.frame(height: 6)
                        Text(sure(p.dakika)).font(.caption2).foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func konusButonu(kisa: Bool) -> some View {
        Link(destination: URL(string: "macasistan://sohbet")!) {
            Label(kisa ? "Konuş" : "Konuş", systemImage: "bubble.left.and.bubble.right.fill")
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(.tint.opacity(0.18), in: Capsule())
        }
    }

    @ViewBuilder
    private var duraklatButonu: some View {
        if duraklatildi {
            Button(intent: DevamIntent()) { Image(systemName: "play.fill").font(.caption) }
                .buttonStyle(.bordered).controlSize(.small).tint(.orange)
        } else {
            Button(intent: DuraklatIntent(dakika: 60)) { Image(systemName: "pause.fill").font(.caption) }
                .buttonStyle(.bordered).controlSize(.small)
                .help("1 saat duraklat")
        }
    }

    private var altButonlar: some View {
        HStack(spacing: 6) {
            konusButonu(kisa: false)
            Link(destination: URL(string: "macasistan://sorular")!) {
                Label(s.bekleyen > 0 ? "\(s.bekleyen) kart" : "Kartlar", systemImage: "questionmark.bubble.fill")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background((s.bekleyen > 0 ? Color.orange : Color.secondary).opacity(0.18), in: Capsule())
            }
            duraklatButonu
        }
    }

    private func sure(_ dk: Int) -> String {
        dk >= 60 ? "\(dk / 60) sa \(dk % 60) dk" : "\(dk) dk"
    }
}

@main
struct MacAsistanWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedStore.widgetKind, provider: Provider()) { entry in
            MacAsistanWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("MacAsistan")
        .description("Şu an ne yaptığın, yapılacaklar, asistanın kartları ve hızlı işlemler.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}
