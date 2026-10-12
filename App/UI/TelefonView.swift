import SwiftUI

/// Ben sekmesindeki "iPhone" bölümü: Tailscale durumu, QR ile eşleme, push anahtarı
struct TelefonView: View {
    @ObservedObject private var telefon = Telefon.shared
    @State private var qrGoster = false

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("Tailscale") {
                    if let ad = telefon.tailscaleAdi {
                        Label(ad, systemImage: "checkmark.shield").foregroundStyle(.green).textSelection(.enabled)
                    } else {
                        HStack {
                            Text("Bağlı değil — Tailscale'i açıp giriş yap").foregroundStyle(.orange)
                            Button("Yenile") { telefon.tailscaleYenile() }.controlSize(.small)
                        }
                    }
                }
                LabeledContent("Eşleme") {
                    if telefon.eslendi {
                        HStack {
                            Text(telefon.bagliCihazlar.isEmpty
                                 ? "\(telefon.kayit?.cihazlar.count ?? 0) cihaz kayıtlı · şu an bağlı değil"
                                 : "Bağlı: \(telefon.bagliCihazlar.joined(separator: ", "))")
                                .foregroundStyle(telefon.bagliCihazlar.isEmpty ? Color.secondary : .green)
                            Button(qrGoster ? "QR'ı gizle" : "QR'ı göster") { qrGoster.toggle() }.controlSize(.small)
                            Button("Eşlemeyi kaldır", role: .destructive) { telefon.eslemeyiKaldir(); qrGoster = false }
                                .controlSize(.small)
                        }
                    } else {
                        Button("iPhone'u eşle") { telefon.eslemeOlustur(); qrGoster = true }
                    }
                }
                if qrGoster, telefon.eslendi {
                    if let qr = telefon.qrGorseli() {
                        HStack(alignment: .top, spacing: 14) {
                            Image(nsImage: qr).interpolation(.none).resizable().frame(width: 180, height: 180)
                            Text("iPhone'daki MacAsistan uygulamasıyla bu kodu tara. Kod, bu Mac'e bağlanmak için gizli bir anahtar içerir; kimseyle paylaşma.\n\nYeni bir kod üretmek eski eşlemeyi geçersiz kılar: Eşlemeyi kaldır → iPhone'u eşle.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text("QR için Tailscale adresi gerekiyor.").font(.caption).foregroundStyle(.orange)
                    }
                }
                LabeledContent("Bildirim anahtarı (APNs)") {
                    if let a = telefon.apnsAnahtari {
                        Label("AuthKey_\(a.id).p8", systemImage: "checkmark").foregroundStyle(.green)
                    } else {
                        HStack {
                            Text("Yok").foregroundStyle(.orange)
                            Button("Klasörü aç") {
                                try? FileManager.default.createDirectory(at: telefon.anahtarKlasoru, withIntermediateDirectories: true)
                                NSWorkspace.shared.open(telefon.anahtarKlasoru)
                            }.controlSize(.small)
                        }
                    }
                }
                if telefon.kuyruktaki > 0 {
                    Label("\(telefon.kuyruktaki) bildirim internet gelince gönderilecek", systemImage: "tray.full")
                        .font(.caption).foregroundStyle(.orange)
                }
                if let h = telefon.sonHata {
                    Text(h).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                }
                Text("Mac başında değilken (2 dk boşta ya da ekran kilitli) bildirimler iPhone'a da gider.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: { Label("iPhone", systemImage: "iphone") }
        .onAppear { telefon.tailscaleYenile() }
    }
}
