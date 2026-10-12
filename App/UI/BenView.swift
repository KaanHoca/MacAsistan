import SwiftUI

/// Kendini tanıttığın yer + asistanın seni nasıl gördüğü + ayarlar.
struct BenView: View {
    @EnvironmentObject var state: AppState
    @State private var metin = ""
    @State private var kaydedildi = false
    @State private var ogrenilen = ""
    @State private var rapor = ""

    static let sablon = """
    # Ben

    ## Kimim, ne iş yapıyorum?


    ## Şu anki önceliklerim / en önemli projelerim


    ## Çalışma saatlerim ve ritmim
    (Ne zaman verimli olursun, ne zaman mola verirsin?)


    ## Günlük ya da haftalık rutin işlerim
    (Ör. faturalar, mailler, yedekler, müşteri dönüşleri…)


    ## Asistandan beklentim
    (Ne sıklıkta soru sorsun, ne tür hatırlatmalar istersin, üslup?)


    ## Rahatsız edilmek istemediğim durumlar


    ## Bilmesi gereken başka şeyler

    """

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Asistan seni tanımak için bunu okur. İstediğin kadar yaz, istediğin zaman güncelle.")
                            .font(.callout).foregroundStyle(.secondary)
                        TextEditor(text: $metin)
                            .font(.system(.body, design: .default))
                            .frame(minHeight: 320)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(alignment: .bottomTrailing) {
                                HStack(spacing: 4) {
                                    Text("Konuşarak ekle").font(.caption2).foregroundStyle(.secondary)
                                    MikrofonButonu(metin: $metin)
                                }
                                .padding(6)
                                .background(.regularMaterial, in: Capsule())
                                .padding(8)
                            }
                        HStack {
                            Button("Kaydet") {
                                Memory.yaz(Paths.ben, metin)
                                kaydedildi = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { kaydedildi = false }
                            }.buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                            if kaydedildi { Label("Kaydedildi", systemImage: "checkmark").foregroundStyle(.green) }
                            Spacer()
                            Button("Klasörü aç") { NSWorkspace.shared.open(Paths.hafiza) }
                        }
                    }
                } label: { Label("Kendini tanıt", systemImage: "person.text.rectangle") }

                GroupBox {
                    ScrollView {
                        Text(ogrenilen.isEmpty ? "Henüz bir şey öğrenmedim." : ogrenilen)
                            .font(.callout).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 220)
                    HStack {
                        if state.toparlaniyor {
                            ProgressView().controlSize(.small)
                            Text("Hafızamı toparlıyorum…").font(.caption).foregroundStyle(.secondary)
                        } else if let t = state.sonToparlama {
                            Text("Son toparlama: \(Tarih.uzun.string(from: t))").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Hafıza her gün akşam kendiliğinden toparlanır.").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Şimdi toparla") {
                            Task {
                                await state.hafizayiToparla()
                                ogrenilen = Memory.oku(Paths.ogrenilenler)
                                rapor = Memory.oku(Paths.toparlamaRaporu)
                            }
                        }
                        .controlSize(.small).disabled(state.toparlaniyor)
                        Button("Düzenle") { NSWorkspace.shared.open(Paths.ogrenilenler) }.controlSize(.small)
                    }
                    if !rapor.isEmpty {
                        DisclosureGroup("Son toparlamada neler değişti") {
                            Text(LocalizedStringKey(rapor)).font(.caption).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.caption)
                    }
                } label: { Label("Seni nasıl görüyorum", systemImage: "brain") }

                TelefonView()
                AyarlarView()
            }
            .padding(20)
        }
        .onAppear {
            let m = Memory.oku(Paths.ben)
            metin = m.isEmpty ? Self.sablon : m
            ogrenilen = Memory.oku(Paths.ogrenilenler)
            rapor = Memory.oku(Paths.toparlamaRaporu)
        }
    }
}

struct AyarlarView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        GroupBox {
            Form {
                Toggle("Mac açılınca başlat", isOn: Binding(get: { state.acilistaBaslat }, set: { state.acilistaBaslat = $0 }))
                Stepper("Günlük en fazla \(state.ayarlar.gunlukSoruLimiti) soru",
                        value: $state.ayarlar.gunlukSoruLimiti, in: 0...15)
                Stepper("\(state.ayarlar.dusunmeAraligiDk) dakikada bir düşün",
                        value: $state.ayarlar.dusunmeAraligiDk, in: 15...240, step: 15)
                Picker("Düşünme modeli", selection: $state.ayarlar.dusunmeModeli) {
                    Text("Haiku").tag("haiku"); Text("Sonnet").tag("sonnet"); Text("Opus").tag("opus")
                }
                Picker("Sohbet modeli", selection: $state.ayarlar.sohbetModeli) {
                    Text("Haiku").tag("haiku"); Text("Sonnet").tag("sonnet"); Text("Opus").tag("opus")
                }
                LabeledContent("Erişilebilirlik izni") {
                    if state.erisimIzni { Label("Var", systemImage: "checkmark").foregroundStyle(.green) }
                    else { Button("İzin ver") { state.erisimIzniIste() } }
                }
                LabeledContent("Claude Code hook'ları") {
                    Text(state.hookKurulu ? "Kurulu" : "Kurulu değil").foregroundStyle(state.hookKurulu ? .green : .red)
                }
                LabeledContent("Beyin (claude -p)") {
                    HStack {
                        Circle().fill(state.beyinDurumu == .iyi ? Color.green
                                      : state.beyinDurumu == .hata ? .red : state.beyinDurumu == .uyari ? .orange : .gray)
                            .frame(width: 8, height: 8)
                        Text(state.beyinNotu ?? (state.sonBasariliBeyin.map { "Çalışıyor · son yanıt \(Tarih.saat.string(from: $0))" } ?? "Henüz denenmedi"))
                            .foregroundStyle(.secondary).lineLimit(2)
                        Button("Test et") { Task { await state.beyniTestEt() } }.controlSize(.small)
                    }
                }
                LabeledContent("Hızlı soru kısayolu") {
                    if state.kisayolKayitli { Text("⌥ Space").font(.body.monospaced()) }
                    else { Text("⌥ Space başka bir uygulamada kullanılıyor").foregroundStyle(.red) }
                }
                LabeledContent("Konuşarak sor kısayolu") {
                    if state.dikteKisayolKayitli { Text("⌃ ⌥ Space").font(.body.monospaced()) }
                    else { Text("⌃ ⌥ Space başka bir uygulamada kullanılıyor").foregroundStyle(.red) }
                }
                Toggle("Günaydın brifingi", isOn: $state.ayarlar.sabahBrifingi)
                Stepper("Projeye \(Int(state.ayarlar.donusEsigiSaat)) saat ara verince \"nerede kalmıştın\" notu",
                        value: $state.ayarlar.donusEsigiSaat, in: 4...168, step: 4)
                Toggle("Proje bekçisi (git ve gizli dosya denetimi)", isOn: $state.ayarlar.bekciAktif)
                Toggle("Apple Mail'i izle", isOn: $state.ayarlar.mailAktif)
                LabeledContent("Mail durumu") {
                    if let h = state.mailHata {
                        Text(h).foregroundStyle(.red).font(.caption).lineLimit(3)
                    } else if state.mailler.isEmpty {
                        Button("Şimdi tara") { state.mailTara() }
                    } else {
                        Text("Son 7 gün: \(state.mailler.count) mail, \(state.cevapBekleyenMail) cevaplanmamış")
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("İzlenmeyen uygulamalar") {
                    Text("WhatsApp").foregroundStyle(.secondary)
                }
            }
            .formStyle(.columns)
            .onChange(of: state.ayarlar.gunlukSoruLimiti) { _, _ in kaydet() }
            .onChange(of: state.ayarlar.dusunmeAraligiDk) { _, _ in kaydet() }
            .onChange(of: state.ayarlar.dusunmeModeli) { _, _ in kaydet() }
            .onChange(of: state.ayarlar.sohbetModeli) { _, _ in kaydet() }
            .onChange(of: state.ayarlar.sabahBrifingi) { _, _ in kaydet() }
            .onChange(of: state.ayarlar.donusEsigiSaat) { _, _ in kaydet() }
            .onChange(of: state.ayarlar.bekciAktif) { _, _ in kaydet() }
            .onChange(of: state.ayarlar.mailAktif) { _, yeni in kaydet(); if yeni { state.mailTara() } }
        } label: { Label("Ayarlar", systemImage: "gearshape") }
    }

    private func kaydet() { JSONDosya.yaz(Paths.ayarlar, state.ayarlar) }
}
