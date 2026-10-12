import Foundation

/// `claude -p` (headless Claude Code) çağrılarını yürütür.
/// Kullanıcı ayarları/hook'ları/MCP'ler yüklenmez: bağlam küçük kalır, asistan kendi hook'unu tetiklemez.
enum ClaudeRunner {
    struct Sonuc {
        var metin: String
        var yapisal: [String: Any]?
        var oturum: String?
    }

    enum Hata: LocalizedError {
        case bulunamadi, basarisiz(String)
        var errorDescription: String? {
            switch self {
            case .bulunamadi: "claude komutu bulunamadı (~/.local/bin/claude)."
            case .basarisiz(let s): "Claude çağrısı başarısız: \(s)"
            }
        }
    }

    /// Her çağrının sonucu (başarılı mı, hata metni) — beyin sağlık kontrolü için
    nonisolated(unsafe) static var izleyici: ((Bool, String?) -> Void)?

    static var yol: String? {
        let home = Paths.home.path
        return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                "\(home)/.claude/local/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    enum OturumModu { case yok, yeni(String), devam(String) }

    static func calistir(istek: String,
                         sistem: String? = nil,
                         model: String,
                         sema: String? = nil,
                         araclar: [String] = [],
                         izinler: [String]? = nil,
                         oturum: OturumModu = .yok,
                         ekDizinler: [URL] = [],
                         zamanAsimi: TimeInterval = 300) async throws -> Sonuc {
        guard let claude = yol else {
            izleyici?(false, Hata.bulunamadi.localizedDescription)
            throw Hata.bulunamadi
        }
        var args = ["-p", "--output-format", "json", "--model", model,
                    "--strict-mcp-config", "--setting-sources", "",
                    "--tools", araclar.joined(separator: ",")]
        let izin = izinler ?? araclar
        if !izin.isEmpty { args += ["--allowedTools"] + izin }
        if let sistem { args += ["--append-system-prompt", sistem] }
        if let sema { args += ["--json-schema", sema] }
        for d in ekDizinler { args += ["--add-dir", d.path] }
        switch oturum {
        case .yok: args.append("--no-session-persistence")
        case .yeni(let id): args += ["--session-id", id]
        case .devam(let id): args += ["--resume", id]
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: claude)
        p.arguments = args
        p.currentDirectoryURL = Paths.root
        var env = ProcessInfo.processInfo.environment
        env["MACASISTAN_BRAIN"] = "1"
        env["PATH"] = "\(Paths.home.path)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        let girdi = Pipe(), cikti = Pipe(), hata = Pipe()
        p.standardInput = girdi
        p.standardOutput = cikti
        p.standardError = hata

        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global().async {
                do {
                    try p.run()
                } catch {
                    izleyici?(false, error.localizedDescription)
                    cont.resume(throwing: error); return
                }
                // İstek 64 KB'ı aşabilir: ayrı kuyrukta yaz ki claude erken kapanırsa (SIGPIPE yok sayılıyor)
                // ya da stdout dolarsa iki taraf birbirini beklemesin
                DispatchQueue.global().async {
                    try? girdi.fileHandleForWriting.write(contentsOf: Data(istek.utf8))
                    try? girdi.fileHandleForWriting.close()
                }
                let hataTampon = VeriTamponu()
                let hataGrubu = DispatchGroup()
                hataGrubu.enter()
                DispatchQueue.global().async {
                    hataTampon.veri = hata.fileHandleForReading.readDataToEndOfFile()
                    hataGrubu.leave()
                }

                let bekci = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + zamanAsimi, execute: bekci)
                // Boru dolmasın diye çıktıyı süreç bitmeden oku
                let veri = cikti.fileHandleForReading.readDataToEndOfFile()
                hataGrubu.wait()
                let hataVeri = hataTampon.veri
                p.waitUntilExit()
                bekci.cancel()

                guard let j = try? JSONSerialization.jsonObject(with: veri) as? [String: Any] else {
                    let msg = String(data: hataVeri.isEmpty ? veri : hataVeri, encoding: .utf8) ?? "?"
                    izleyici?(false, String(msg.prefix(200)))
                    cont.resume(throwing: Hata.basarisiz(String(msg.prefix(400)))); return
                }
                if j["is_error"] as? Bool == true {
                    izleyici?(false, String((j["result"] as? String ?? "\(j["subtype"] ?? "")").prefix(200)))
                    cont.resume(throwing: Hata.basarisiz(String((j["result"] as? String ?? "\(j["subtype"] ?? "")").prefix(400))))
                    return
                }
                izleyici?(true, nil)
                cont.resume(returning: Sonuc(metin: j["result"] as? String ?? "",
                                             yapisal: j["structured_output"] as? [String: Any],
                                             oturum: j["session_id"] as? String))
            }
        }
    }
}

/// Arka plan kuyruğunda okunan veriyi taşır (yazma bitmeden okunmaz: DispatchGroup ile beklenir)
private final class VeriTamponu: @unchecked Sendable { var veri = Data() }
