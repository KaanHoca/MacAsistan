import Foundation
import CoreServices

/// ~/Desktop/Projeler'deki dosya değişikliklerini ve git commit'lerini izler.
/// Değişiklikler dakikalık paketler hâlinde proje başına tek olay olarak kaydedilir.
final class ProjectObserver {
    var onOlay: ((Olay) -> Void)?
    private var stream: FSEventStreamRef?
    private let katalog: ProjectCatalog
    private var bekleyen: [String: Set<String>] = [:]   // proje -> göreli yollar
    private var timer: Timer?
    private let q = DispatchQueue(label: "macasistan.fsevents")

    private static let yoksay = [
        "/node_modules/", "/.build/", "/build/", "/DerivedData/", "/.next/", "/dist/",
        "/.turbo/", "/Pods/", "/__pycache__/", "/.venv/", "/venv/", "/.swiftpm/",
        "xcuserdata", ".DS_Store", "/.idea/", "/.vscode/", "/.cache/", ".xcuserstate",
    ]

    init(katalog: ProjectCatalog) { self.katalog = katalog }

    func baslat() {
        katalog.yenile()
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, n, paths, _, _ in
            let me = Unmanaged<ProjectObserver>.fromOpaque(info!).takeUnretainedValue()
            let arr = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            me.isle(Array(arr.prefix(n)))
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(nil, cb, &ctx, [Paths.projeler.path] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 2.0, flags)
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, q)
        FSEventStreamStart(stream)
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.q.async { self?.bosalt() }
        }
    }

    private func isle(_ yollar: [String]) {
        for yol in yollar {
            if yol.hasSuffix("/.git/logs/HEAD") {
                commitOku(yol)
                continue
            }
            if yol.contains("/.git/") || yol.hasSuffix("/.git") { continue }
            if Self.yoksay.contains(where: { yol.contains($0) }) { continue }
            guard let proje = katalog.proje(yol: yol) else { continue }
            let goreli = String(yol.dropFirst(Paths.projeler.path.count + proje.count + 2))
            bekleyen[proje, default: []].insert(goreli)
        }
    }

    private func bosalt() {
        let paket = bekleyen
        bekleyen = [:]
        for (proje, dosyalar) in paket where !dosyalar.isEmpty {
            let liste = dosyalar.sorted()
            let ozet = liste.prefix(12).joined(separator: ", ") + (liste.count > 12 ? " … (+\(liste.count - 12))" : "")
            onOlay?(Olay(kaynak: .proje, tur: "dosya", proje: proje,
                         baslik: "\(liste.count) dosya değişti", detay: ozet))
        }
    }

    private func commitOku(_ yol: String) {
        guard let veri = try? String(contentsOfFile: yol, encoding: .utf8),
              let son = veri.split(separator: "\n").last else { return }
        // Biçim: <eski> <yeni> <ad> <email> <ts> <tz>\t<mesaj>
        let parcalar = son.split(separator: "\t", maxSplits: 1)
        guard parcalar.count == 2 else { return }
        let mesaj = String(parcalar[1])
        guard mesaj.hasPrefix("commit") else { return }   // checkout/pull vb. atla
        let reposuYol = String(yol.dropLast("/.git/logs/HEAD".count))
        onOlay?(Olay(kaynak: .proje, tur: "commit", proje: katalog.proje(yol: reposuYol + "/x"),
                     baslik: mesaj, detay: reposuYol))
    }
}
