import AppKit

/// Apple Mail'i AppleScript ile okur (yalnız okuma). Mail açık değilse dokunmaz, kendisi açmaz.
/// Her turda son 7 günün gelen kutusunu özetler; yeni gelen mailleri içerik özetiyle olay olarak kaydeder.
final class MailObserver {
    struct Mail: Codable {
        var id: String
        var tarih: Date
        var gonderen: String
        var konu: String
        var okundu: Bool
        var cevaplandi: Bool
        var bayrakli: Bool
    }

    var onOlay: ((Olay) -> Void)?
    var onDurum: ((_ mailler: [Mail], _ hata: String?) -> Void)?
    var aktif: () -> Bool = { true }
    private var timer: Timer?
    private let q = DispatchQueue(label: "macasistan.mail")
    private var gorulen: Set<String>
    private var ilkTur: Bool

    private static let ayirac = "\u{1F}"   // alan
    private static let kayitAyirac = "\u{1E}"  // kayıt
    private static let gorulenURL = Paths.root.appendingPathComponent("mail-gorulen.json")
    static let ozetURL = Paths.root.appendingPathComponent("mail.md")

    init() {
        let liste = JSONDosya.oku(Self.gorulenURL, [String].self)
        gorulen = Set(liste ?? [])
        // Hiç kayıt yoksa ilk turda eski mailleri "yeni" sayıp olay yağdırma
        ilkTur = liste == nil
    }

    func baslat() {
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in self?.tara() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.tara() }
    }

    func tara() {
        guard aktif() else { return }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").first != nil else { return }
        q.async { [self] in
            do {
                let mailler = try listele()
                let yeniler = mailler.filter { !gorulen.contains($0.id) }
                if !ilkTur {
                    for m in yeniler.prefix(15) {
                        let ozet = (try? icerik(id: m.id)) ?? ""
                        onOlay?(Olay(ts: m.tarih, kaynak: .mail, tur: "mail", baslik: m.konu,
                                     detay: "Kimden: \(m.gonderen)\(m.okundu ? " · okundu" : "")\n\(ozet)"))
                    }
                }
                ilkTur = false
                gorulen.formUnion(mailler.map(\.id))
                JSONDosya.yaz(Self.gorulenURL, Array(gorulen.suffix(3000)))
                Memory.yaz(Self.ozetURL, Self.ozetMetni(mailler))
                onDurum?(mailler, nil)
            } catch {
                onDurum?([], error.localizedDescription)
            }
        }
    }

    // MARK: - AppleScript

    private func calistir(_ kaynak: String) throws -> String {
        var hata: NSDictionary?
        guard let script = NSAppleScript(source: kaynak) else { throw MailHata.genel("script derlenemedi") }
        let sonuc = script.executeAndReturnError(&hata)
        if let hata {
            let kod = hata[NSAppleScript.errorNumber] as? Int ?? 0
            if kod == -1743 { throw MailHata.izinYok }
            throw MailHata.genel("\(hata[NSAppleScript.errorMessage] ?? kod)")
        }
        return sonuc.stringValue ?? ""
    }

    private func listele() throws -> [Mail] {
        let a = Self.ayirac, k = Self.kayitAyirac
        let kaynak = """
        set fs to "\(a)"
        set rs to "\(k)"
        set sinir to (current date) - (7 * days)
        set cikti to ""
        tell application "Mail"
          set msgs to (messages of inbox whose date received > sinir)
          set n to count of msgs
          if n > 80 then set n to 80
          repeat with i from 1 to n
            set m to item i of msgs
            set d to date received of m
            set cikti to cikti & (message id of m) & fs & (((current date) - d) as string) & fs & (sender of m) & fs & (subject of m) & fs & (read status of m as string) & fs & (was replied to of m as string) & fs & (flagged status of m as string) & rs
          end repeat
        end tell
        return cikti
        """
        let ham = try calistir(kaynak)
        let simdi = Date.now
        return ham.components(separatedBy: k).compactMap { kayit in
            let p = kayit.components(separatedBy: a)
            guard p.count == 7 else { return nil }
            // AppleScript tarih farkı: kaç saniye önce geldiği (yerel ayardan bağımsız)
            let once = Double(p[1].replacingOccurrences(of: ",", with: ".")) ?? 0
            let tarih = simdi.addingTimeInterval(-once)
            return Mail(id: p[0], tarih: tarih, gonderen: p[2], konu: p[3],
                        okundu: p[4] == "true", cevaplandi: p[5] == "true", bayrakli: p[6] == "true")
        }
        .sorted { $0.tarih > $1.tarih }
    }

    /// Tek bir mailin ilk ~500 karakteri.
    private func icerik(id: String) throws -> String {
        let guvenliId = id.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let kaynak = """
        tell application "Mail"
          set m to first message of inbox whose message id is "\(guvenliId)"
          set c to content of m
          if length of c > 500 then set c to text 1 thru 500 of c
          return c
        end tell
        """
        return try calistir(kaynak)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    enum MailHata: LocalizedError {
        case izinYok, genel(String)
        var errorDescription: String? {
            switch self {
            case .izinYok: "Mail'e erişim izni yok (Sistem Ayarları → Gizlilik ve Güvenlik → Otomasyon → MacAsistan → Mail)."
            case .genel(let s): "Mail okunamadı: \(s)"
            }
        }
    }

    // MARK: - Özet

    static func ozetMetni(_ mailler: [Mail]) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "tr_TR"); f.dateFormat = "d MMM HH:mm"
        let satirlar = mailler.map { m in
            var etiket: [String] = []
            if !m.okundu { etiket.append("okunmadı") }
            if m.cevaplandi { etiket.append("cevaplandı") }
            if m.bayrakli { etiket.append("⚑ bayraklı") }
            return "- \(f.string(from: m.tarih)) — \(m.gonderen) — \(m.konu)\(etiket.isEmpty ? "" : " [\(etiket.joined(separator: ", "))]")"
        }
        return "# Gelen kutusu (son 7 gün, \(Tarih.saat.string(from: .now)) itibarıyla)\n\n" +
            (satirlar.isEmpty ? "(mail yok)" : satirlar.joined(separator: "\n")) + "\n"
    }
}
