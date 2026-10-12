import SwiftUI

/// Mac'teki "Sohbet" sekmesi: canlı sohbet, yeni sohbet, geçmiş sohbetler
struct SohbetEkrani: View {
    @EnvironmentObject var baglanti: Baglanti
    @State private var metin = ""
    @State private var gecmis = false
    @FocusState private var odak: Bool

    private var mesajlar: [SohbetMesaji] { baglanti.veri?.sohbet ?? [] }
    private var bekliyor: Bool { baglanti.veri?.sohbetBekliyor ?? false }
    private var bagli: Bool { baglanti.durum == .bagli }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { kaydir in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if mesajlar.isEmpty {
                                Text("Merhaba! Çalışmaların, projelerin ya da günün hakkında bir şey sorabilirsin. \"Yarın 10'da faturayı hatırlat\" gibi şeyler de söyleyebilirsin.")
                                    .foregroundStyle(.secondary).padding(.top, 30)
                            }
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
                        withAnimation { kaydir.scrollTo(id, anchor: .bottom) }
                    }
                    .onChange(of: bekliyor) { _, b in
                        if b { withAnimation { kaydir.scrollTo("bekliyor", anchor: .bottom) } }
                    }
                    .onAppear { kaydir.scrollTo(mesajlar.last?.id, anchor: .bottom) }
                }
                Divider()
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Yaz…", text: $metin, axis: .vertical)
                        .lineLimit(1...6)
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
            .navigationTitle("Sohbet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { gecmis = true } label: { Image(systemName: "clock.arrow.circlepath") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { baglanti.yap(UzakIstek(tip: .yeniSohbet)) } label: { Image(systemName: "square.and.pencil") }
                        .disabled(!bagli || bekliyor || mesajlar.isEmpty)
                }
            }
            .sheet(isPresented: $gecmis) { GecmisSohbetler() }
            .mobilCerceve()
        }
    }
}

private struct GecmisSohbetler: View {
    @EnvironmentObject var baglanti: Baglanti
    @Environment(\.dismiss) private var kapat

    var body: some View {
        NavigationStack {
            List {
                ForEach(baglanti.veri?.arsiv ?? []) { a in
                    NavigationLink { ArsivDetay(arsiv: a) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(a.baslik).font(.headline).lineLimit(1)
                            if let o = a.ozet { Text(o).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                            Text("\(MTarih.gunSaat(a.bitis)) · \(a.mesajSayisi) mesaj").font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                    .swipeActions {
                        Button("Sil", role: .destructive) { baglanti.yap(UzakIstek(tip: .arsivSil, arsivId: a.id)) }
                    }
                }
            }
            .overlay {
                if (baglanti.veri?.arsiv ?? []).isEmpty {
                    ContentUnavailableView("Geçmiş sohbet yok", systemImage: "clock")
                }
            }
            .navigationTitle("Geçmiş sohbetler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Kapat") { kapat() } }
        }
    }
}

private struct ArsivDetay: View {
    @EnvironmentObject var baglanti: Baglanti
    @Environment(\.dismiss) private var kapat
    let arsiv: UzakArsiv
    @State private var mesajlar: [SohbetMesaji]?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let o = arsiv.ozet {
                    Kutu(baslik: "Özet") { Text(o).font(.callout) }
                }
                if let mesajlar {
                    ForEach(mesajlar) { m in
                        // Arşivde butonlar işlemez: yalnız metin
                        HStack {
                            if m.rol == .sen { Spacer(minLength: 40) }
                            Text(markdown(m.metin)).padding(10)
                                .background(m.rol == .sen ? Color.accentColor.opacity(0.22) : Color(.secondarySystemGroupedBackground),
                                            in: RoundedRectangle(cornerRadius: 14))
                            if m.rol == .asistan { Spacer(minLength: 40) }
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
                }
            }
            .padding(12)
        }
        .navigationTitle(arsiv.baslik)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Devam et") {
                baglanti.yap(UzakIstek(tip: .sohbeteDevam, arsivId: arsiv.id))
                kapat()
            }
        }
        .task {
            let y = await baglanti.calistir(UzakIstek(tip: .arsivDetay, arsivId: arsiv.id))
            mesajlar = y?.mesajlar ?? []
        }
    }
}
