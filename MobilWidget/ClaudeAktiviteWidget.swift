import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct MobilWidgetPaketi: WidgetBundle {
    var body: some Widget { ClaudeAktiviteWidget() }
}

/// Kilit ekranı ve Dynamic Island: Mac'teki Claude Code işleri
struct ClaudeAktiviteWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ClaudeAktiviteAttributes.self) { baglam in
            KilitEkrani(durum: baglam.state, macAdi: baglam.attributes.macAdi)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(Self.adres(baglam.state))
        } dynamicIsland: { baglam in
            let d = baglam.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(d.izinBekleyen != nil ? "İzin" : "Claude", systemImage: d.izinBekleyen != nil ? "lock.shield" : "terminal")
                        .font(.caption.bold()).foregroundStyle(renk(d))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(ozet(d)).font(.caption).foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    IsListesi(durum: d, sinir: 2)
                }
            } compactLeading: {
                Image(systemName: d.izinBekleyen != nil ? "lock.shield.fill" : "terminal.fill").foregroundStyle(renk(d))
            } compactTrailing: {
                if d.izinBekleyen != nil {
                    Text("İzin").font(.caption2.bold()).foregroundStyle(.orange)
                } else if let ilk = d.isler.first(where: { $0.durum == ClaudeAktiviteAttributes.Is.calisiyor }) {
                    Text(timerInterval: Date(timeIntervalSince1970: ilk.baslangic)...Date.distantFuture, countsDown: false)
                        .monospacedDigit().font(.caption2).frame(maxWidth: 44)
                } else {
                    Image(systemName: "checkmark").foregroundStyle(.green)
                }
            } minimal: {
                Image(systemName: d.izinBekleyen != nil ? "lock.shield.fill" : "terminal.fill").foregroundStyle(renk(d))
            }
            .widgetURL(Self.adres(d))
        }
    }

    static func adres(_ d: ClaudeAktiviteAttributes.ContentState) -> URL? {
        let hedef = d.izinBekleyen ?? d.isler.first
        return URL(string: "macasistanmobil://terminal/\(hedef?.id ?? "")")
    }
}

private func renk(_ d: ClaudeAktiviteAttributes.ContentState) -> Color {
    d.izinBekleyen != nil ? .orange : d.calisan > 0 ? .blue : .green
}

private func ozet(_ d: ClaudeAktiviteAttributes.ContentState) -> String {
    if d.izinBekleyen != nil { return "izin bekliyor" }
    if d.calisan > 0 { return d.calisan == 1 ? "çalışıyor" : "\(d.calisan) iş çalışıyor" }
    return "bitti"
}

private struct KilitEkrani: View {
    let durum: ClaudeAktiviteAttributes.ContentState
    let macAdi: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Claude Code", systemImage: "terminal.fill").font(.caption.bold()).foregroundStyle(renk(durum))
                Spacer()
                Text("\(macAdi) · \(ozet(durum))").font(.caption2).foregroundStyle(.secondary)
            }
            IsListesi(durum: durum, sinir: 3)
        }
        .padding(14)
        .foregroundStyle(.white)
    }
}

/// İşler; izin bekleyen varsa komutu ve Evet / Hayır butonları
private struct IsListesi: View {
    let durum: ClaudeAktiviteAttributes.ContentState
    let sinir: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let izin = durum.izinBekleyen, let soru = izin.soruId {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(izin.ad) izin istiyor").font(.subheadline.bold())
                    if let a = izin.ayrinti, !a.isEmpty {
                        Text(a).font(.caption.monospaced()).lineLimit(2).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button(intent: IzinNiyeti(soruId: soru, evet: true)) {
                            Label("Evet", systemImage: "checkmark").frame(maxWidth: .infinity)
                        }
                        .tint(.orange)
                        Button(intent: IzinNiyeti(soruId: soru, evet: false)) {
                            Label("Hayır", systemImage: "xmark").frame(maxWidth: .infinity)
                        }
                        .tint(.gray)
                    }
                    .buttonStyle(.borderedProminent)
                    .font(.caption.bold())
                }
            }
            ForEach(durum.isler.filter { $0.id != durum.izinBekleyen?.id }.prefix(sinir)) { is_ in
                HStack(spacing: 6) {
                    Circle().fill(is_.durum == ClaudeAktiviteAttributes.Is.calisiyor ? Color.blue : .green).frame(width: 7, height: 7)
                    Text(is_.ad).font(.caption.bold()).lineLimit(1)
                    Text(is_.istek).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    if is_.durum == ClaudeAktiviteAttributes.Is.calisiyor {
                        Text(timerInterval: Date(timeIntervalSince1970: is_.baslangic)...Date.distantFuture, countsDown: false)
                            .monospacedDigit().font(.caption2).foregroundStyle(.secondary).frame(maxWidth: 50, alignment: .trailing)
                    } else {
                        Text(is_.durum).font(.caption2).foregroundStyle(.green)
                    }
                }
            }
        }
    }
}
