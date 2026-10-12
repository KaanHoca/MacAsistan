import AVFoundation
import Speech
import SwiftUI

/// Türkçe konuşma → yazı. Aynı anda tek alan dinlenir; sessizlik olunca kendiliğinden durur.
@MainActor
final class Dikte: ObservableObject {
    static let shared = Dikte()

    /// Şu an dinlenen alanın kimliği
    @Published private(set) var aktifId: UUID?
    @Published private(set) var hata: String?

    private let tanici = SFSpeechRecognizer(locale: Locale(identifier: "tr-TR"))
    private let motor = AVAudioEngine()
    private var istek: SFSpeechAudioBufferRecognitionRequest?
    private var gorev: SFSpeechRecognitionTask?
    private var sessizlik: Timer?
    private var oturum = 0
    /// Tanınan metnin yazılacağı yer; iptalde nil olur ki geç gelen sonuç alana geri yazılmasın
    private var hedef: ((String) -> Void)?

    func degistir(id: UUID, guncelle: @escaping (String) -> Void) {
        if aktifId == id { durdur() } else { Task { await baslat(id: id, guncelle: guncelle) } }
    }

    func baslat(id: UUID, guncelle: @escaping (String) -> Void) async {
        iptal()
        hata = nil

        let yetki = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard yetki == .authorized else {
            hata = "Konuşma tanıma izni yok (Sistem Ayarları → Gizlilik ve Güvenlik → Konuşma Tanıma)."
            return
        }
        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
            let izin = await AVCaptureDevice.requestAccess(for: .audio)
            guard izin else {
                hata = "Mikrofon izni yok (Sistem Ayarları → Gizlilik ve Güvenlik → Mikrofon)."
                return
            }
        }
        guard let tanici, tanici.isAvailable else {
            hata = "Türkçe konuşma tanıma şu an kullanılamıyor."
            return
        }

        let istek = SFSpeechAudioBufferRecognitionRequest()
        istek.shouldReportPartialResults = true
        istek.addsPunctuation = true
        if tanici.supportsOnDeviceRecognition { istek.requiresOnDeviceRecognition = true }
        self.istek = istek

        let giris = motor.inputNode
        let bicim = giris.outputFormat(forBus: 0)
        // Mikrofon yoksa (ör. Mac mini, çıkarılmış USB mikrofon) biçim 0 Hz/0 kanal olur; installTap çöker
        guard bicim.channelCount > 0, bicim.sampleRate > 0 else {
            self.istek = nil
            hata = "Kullanılabilir mikrofon bulunamadı."
            return
        }
        giris.removeTap(onBus: 0)
        giris.installTap(onBus: 0, bufferSize: 1024, format: bicim) { tampon, _ in
            istek.append(tampon)
        }
        motor.prepare()
        do {
            try motor.start()
        } catch {
            hata = "Mikrofon açılamadı: \(error.localizedDescription)"
            giris.removeTap(onBus: 0)
            return
        }

        oturum += 1
        let buOturum = oturum
        hedef = guncelle
        aktifId = id
        sessizlikSayaci(sure: 8)   // hiç konuşulmazsa 8 sn sonra kapan

        gorev = tanici.recognitionTask(with: istek) { [weak self] sonuc, hataVar in
            let metin = sonuc?.bestTranscription.formattedString
            let bitti = sonuc?.isFinal ?? false
            Task { @MainActor in
                // Eski ya da iptal edilmiş bir oturumun geç gelen sonucu hiçbir şeye dokunmasın
                guard let self, buOturum == self.oturum, let hedef = self.hedef else { return }
                if let metin, !metin.isEmpty { hedef(metin) }
                if bitti || hataVar != nil {
                    self.durdur()
                    self.gorev = nil
                    self.hedef = nil
                } else if metin != nil {
                    self.sessizlikSayaci(sure: 2.5)
                }
            }
        }
    }

    /// Dinlemeyi bitirir ve geç gelecek sonuçları yok sayar (gönderildi / panel kapandı).
    func iptal() {
        oturum += 1
        hedef = nil
        gorev?.cancel()
        gorev = nil
        durdur()
    }

    /// Dinlemeyi bitirir; son sonuç yine de alana yazılır.
    func durdur() {
        sessizlik?.invalidate()
        sessizlik = nil
        if motor.isRunning {
            motor.stop()
            motor.inputNode.removeTap(onBus: 0)
        }
        istek?.endAudio()
        istek = nil
        aktifId = nil
    }

    private func sessizlikSayaci(sure: TimeInterval) {
        sessizlik?.invalidate()
        sessizlik = Timer.scheduledTimer(withTimeInterval: sure, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.durdur() }
        }
    }
}

/// Bir metin alanının yanına konan mikrofon. Söylenenler alandaki mevcut metnin sonuna eklenir.
struct MikrofonButonu: View {
    @Binding var metin: String
    /// Değeri her arttığında dinlemeyi başlatır (ör. ⌃⌥Space ile açılan panel)
    var tetik: Int = 0
    @ObservedObject private var dikte = Dikte.shared
    @State private var id = UUID()
    @State private var taban = ""
    @State private var hataGoster = false

    private var aktif: Bool { dikte.aktifId == id }

    var body: some View {
        Button(action: degistir) {
            Image(systemName: aktif ? "mic.fill" : "mic")
                .foregroundStyle(aktif ? Color.red : Color.secondary)
                .symbolEffect(.pulse, isActive: aktif)
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.borderless)
        .help(aktif ? "Dikteyi durdur" : "Konuşarak yaz (Türkçe)")
        .onChange(of: dikte.hata) { _, h in hataGoster = h != nil && dikte.aktifId == nil && sonBasilan }
        .popover(isPresented: $hataGoster) {
            Text(dikte.hata ?? "").font(.callout).padding(10).frame(width: 260)
        }
        .onChange(of: tetik) { _, _ in if !aktif { degistir() } }
    }

    @State private var sonBasilan = false

    private func degistir() {
        sonBasilan = true
        if aktif { dikte.durdur(); return }
        taban = metin.trimmingCharacters(in: .whitespacesAndNewlines)
        dikte.degistir(id: id) { yazi in
            metin = taban.isEmpty ? yazi : taban + " " + yazi
        }
    }
}
