import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let snap: WidgetSnapshot
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, snap: .ornek)
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snap: SharedStore.load() ?? .ornek))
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
        s.simdiDakika = 25
        s.claudeOturum = 1
        s.sonIstek = "Tersane düğmesini dükkânın altına al"
        s.asistanNotu = "Bugün gemi süslerine odaklandın."
        s.bekleyen = 2
        s.gorevler = ["Fatura kes", "Akoria review'a bak"]
        s.bugunProjeler = [.init(ad: "Earmonia", dakika: 140), .init(ad: "fabrika", dakika: 55)]
        return s
    }
}

// MARK: - Görünümler

struct MacAsistanWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var s: WidgetSnapshot { entry.snap }

    var body: some View {
        switch family {
        case .systemSmall: small
        case .systemLarge: large
        default: medium
        }
    }

    private var baslik: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles").foregroundStyle(.tint)
            Text("MacAsistan").font(.caption.weight(.semibold))
            Spacer()
            if s.claudeOturum > 0 {
                Label("\(s.claudeOturum)", systemImage: "terminal")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.orange)
            }
        }
    }

    private var simdiBlok: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("ŞU AN").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            Text(s.simdi).font(.headline).lineLimit(2).minimumScaleFactor(0.75)
            if s.simdiDakika > 0 {
                Text(sure(s.simdiDakika)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var butonlar: some View {
        HStack(spacing: 6) {
            Link(destination: URL(string: "macasistan://sohbet")!) {
                Label("Konuş", systemImage: "bubble.left.and.bubble.right.fill")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(.tint.opacity(0.18), in: Capsule())
            }
            Link(destination: URL(string: "macasistan://sorular")!) {
                Label(s.bekleyen > 0 ? "\(s.bekleyen)" : "Sorular", systemImage: "questionmark.bubble.fill")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background((s.bekleyen > 0 ? Color.orange : Color.secondary).opacity(0.18), in: Capsule())
            }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            baslik
            simdiBlok
            Spacer(minLength: 0)
            butonlar
        }
    }

    /// Orta boy: metinler tam genişlikte, sağda yalnız butonlar ve yapılacaklar.
    private var medium: some View {
        VStack(alignment: .leading, spacing: 6) {
            baslik
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(s.simdi).font(.subheadline.weight(.semibold)).lineLimit(1)
                            .minimumScaleFactor(0.75)
                        if s.simdiDakika > 0 {
                            Text(sure(s.simdiDakika)).font(.caption2).foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                    if let not = s.asistanNotu {
                        Text(not).font(.caption)
                            .lineLimit(4)
                            .minimumScaleFactor(0.8)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let istek = s.sonIstek {
                        Label(istek, systemImage: "terminal").font(.caption2)
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Link(destination: URL(string: "macasistan://sohbet")!) {
                        Label("Konuş", systemImage: "bubble.left.and.bubble.right.fill")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 5)
                            .background(.tint.opacity(0.18), in: Capsule())
                    }
                    Link(destination: URL(string: "macasistan://sorular")!) {
                        Label(s.bekleyen > 0 ? "\(s.bekleyen) soru" : "Sorular", systemImage: "questionmark.bubble.fill")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 5)
                            .background((s.bekleyen > 0 ? Color.orange : Color.secondary).opacity(0.18), in: Capsule())
                    }
                }
                .frame(width: 96)
            }
            if let ilk = s.gorevler.first {
                Label(ilk + (s.gorevler.count > 1 ? "  (+\(s.gorevler.count - 1))" : ""), systemImage: "circle")
                    .font(.caption2).lineLimit(1)
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            baslik
            simdiBlok
            if let not = s.asistanNotu {
                Text(not).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            if let istek = s.sonIstek {
                Label(istek, systemImage: "terminal").font(.caption)
                    .foregroundStyle(.secondary).lineLimit(2)
            }
            if !s.bugunProjeler.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("BUGÜN").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    let enCok = max(s.bugunProjeler.map(\.dakika).max() ?? 1, 1)
                    ForEach(s.bugunProjeler.prefix(4), id: \.self) { p in
                        HStack {
                            Text(p.ad).font(.caption).frame(width: 90, alignment: .leading).lineLimit(1)
                            GeometryReader { g in
                                Capsule().fill(.tint.opacity(0.5))
                                    .frame(width: g.size.width * CGFloat(p.dakika) / CGFloat(enCok))
                            }.frame(height: 6)
                            Text(sure(p.dakika)).font(.caption2).foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            }
            gorevListesi(limit: 4)
            Spacer(minLength: 0)
            butonlar
        }
    }

    @ViewBuilder
    private func gorevListesi(limit: Int) -> some View {
        if !s.gorevler.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("YAPILACAKLAR").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                ForEach(s.gorevler.prefix(limit), id: \.self) { g in
                    Label(g, systemImage: "circle").font(.caption).lineLimit(1)
                }
            }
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
        .description("Şu an ne yaptığın, asistanın notları ve hızlı konuşma butonu.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
