import SwiftUI

struct GorevlerView: View {
    @EnvironmentObject var state: AppState
    @State private var yeni = ""
    @State private var saatVar = false
    @State private var saat = Date.now
    @State private var hergun = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                TextField("Yeni iş ekle…", text: $yeni, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...3).onSubmit(ekle)
                MikrofonButonu(metin: $yeni)
                Toggle("Saat", isOn: $saatVar).toggleStyle(.checkbox)
                if saatVar {
                    DatePicker("", selection: $saat, displayedComponents: .hourAndMinute).labelsHidden().frame(width: 80)
                }
                Toggle("Her gün", isOn: $hergun).toggleStyle(.checkbox)
                Button("Ekle", action: ekle).disabled(yeni.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(16)
            Divider()
            List {
                let acik = state.gorevler.filter { !$0.tamamBugun }
                let biten = state.gorevler.filter { $0.tamamBugun }
                Section("Açık (\(acik.count))") {
                    ForEach(acik) { g in GorevSatir(g: g) }
                }
                if !biten.isEmpty {
                    Section("Tamamlanan") {
                        ForEach(biten.suffix(30).reversed()) { g in GorevSatir(g: g) }
                    }
                }
            }
        }
    }

    private func ekle() {
        let b = yeni.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !b.isEmpty else { return }
        state.gorevEkle(Gorev(baslik: b,
                              tarih: hergun ? nil : (saatVar ? Tarih.bugun : nil),
                              saat: saatVar ? Tarih.saat.string(from: saat) : nil,
                              tekrar: hergun ? "gunluk" : nil))
        yeni = ""
    }
}

struct GorevSatir: View {
    @EnvironmentObject var state: AppState
    let g: Gorev
    var body: some View {
        HStack {
            Button { state.gorevDegistir(g) } label: {
                Image(systemName: g.tamamBugun ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(g.tamamBugun ? .green : .secondary)
            }.buttonStyle(.plain)
            Text(g.baslik).strikethrough(g.tamamBugun)
            if g.tekrar == "gunluk" { Image(systemName: "repeat").font(.caption).foregroundStyle(.secondary) }
            if let s = g.saat { Text("⏰ \(s)").font(.caption).foregroundStyle(.secondary) }
            if let t = g.tarih, g.tekrar == nil { Text(t).font(.caption).foregroundStyle(.secondary) }
            if g.kaynak != "sen" { Text(g.kaynak).font(.caption2).foregroundStyle(.purple) }
            Spacer()
            Button { state.gorevSil(g) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
        }
    }
}
