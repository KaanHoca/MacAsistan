import SwiftUI

/// Menü çubuğu simgesine tıklayınca açılan küçük panel.
struct PanelView: View {
    @EnvironmentObject var state: AppState
    @State private var hizliMesaj = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.tint)
                Text("MacAsistan").font(.headline)
                Spacer()
                if state.dusunuyor { ProgressView().controlSize(.small) }
            }

            if state.duraklatildi, let b = state.duraklatBitis {
                HStack {
                    Label("Duraklatıldı · \(Tarih.saat.string(from: b)) saatine kadar", systemImage: "pause.circle.fill")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Devam et") { state.devamEt() }.controlSize(.small)
                }
                .padding(8)
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("ŞU AN").font(.caption2.bold()).foregroundStyle(.secondary)
                Text(state.simdiMetni).font(.title3.weight(.semibold)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let not = state.durumNotu {
                    // Menü panelinde Text kendiliğinden sarmıyor; dikeyde serbest bırak
                    Text(not).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !state.claudeOturumlari.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(state.claudeOturumlari.prefix(3), id: \.id) { o in
                        Label {
                            Text("\(o.proje ?? "?"): \(o.sonIstek ?? "—")").lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: o.calisiyor ? "terminal.fill" : "terminal")
                                .foregroundStyle(o.calisiyor ? .orange : .secondary)
                        }
                        .font(.caption)
                    }
                }
            }

            if !state.bekleyenKartlar.isEmpty {
                Button {
                    AnaPencere.goster(.kartlar)
                } label: {
                    Label("\(state.bekleyenKartlar.count) soru/öneri seni bekliyor", systemImage: "questionmark.bubble.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderedProminent).tint(.orange)
            }

            if !state.acikGorevler.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("YAPILACAKLAR").font(.caption2.bold()).foregroundStyle(.secondary)
                    ForEach(state.acikGorevler.prefix(4)) { g in
                        Button { state.gorevDegistir(g) } label: {
                            Label(g.baslik + (g.saat.map { "  ⏰ \($0)" } ?? ""), systemImage: "circle")
                                .font(.callout).lineLimit(1)
                        }.buttonStyle(.plain)
                    }
                }
            }

            HStack {
                TextField("Asistana bir şey sor…", text: $hizliMesaj, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...5)
                    .onSubmit(gonder)
                MikrofonButonu(metin: $hizliMesaj)
                Button(action: gonder) { Image(systemName: "paperplane.fill") }
                    .disabled(hizliMesaj.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Divider()
            HStack {
                Button("Aç") { AnaPencere.goster(.simdi) }
                Button("Şimdi düşün") { Task { await state.dusun() } }.disabled(state.dusunuyor)
                DuraklatMenusu()
                Spacer()
                Button("Çık") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .font(.callout)

            if let h = state.sonHata {
                Text(h).font(.caption2).foregroundStyle(.red).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func gonder() {
        Dikte.shared.iptal()
        let m = hizliMesaj
        hizliMesaj = ""
        state.gonder(m)
        AnaPencere.goster(.sohbet)
    }
}

struct DuraklatMenusu: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        if state.duraklatildi {
            Button("Devam et") { state.devamEt() }
        } else {
            Menu("Duraklat") {
                Button("30 dakika") { state.duraklat(dakika: 30) }
                Button("1 saat") { state.duraklat(dakika: 60) }
                Button("3 saat") { state.duraklat(dakika: 180) }
                Button("Yarın sabaha kadar") { state.duraklat(dakika: nil) }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }
}
