#if os(iOS)
import AppIntents

/// Canlı karttaki Evet / Hayır. LiveActivityIntent uygulamanın kendi sürecinde çalışır (gerekirse arka planda
/// başlatılır); asıl işi uygulama `IzinCevaplayici.cevapla` ile bağlar. Widget uzantısında bu boş kalır.
@MainActor
enum IzinCevaplayici {
    static var cevapla: ((_ soruId: String, _ evet: Bool) async -> String?)?
}

struct IzinNiyeti: LiveActivityIntent {
    static var title: LocalizedStringResource = "Claude Code iznini cevapla"
    static var description = IntentDescription("Mac'teki Claude Code'un izin sorusunu cevaplar.")
    /// Kilitli telefonda kimse onay veremesin
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Soru") var soruId: String
    @Parameter(title: "Evet") var evet: Bool

    init() {}
    init(soruId: String, evet: Bool) {
        self.soruId = soruId
        self.evet = evet
    }

    func perform() async throws -> some IntentResult {
        _ = await IzinCevaplayici.cevapla?(soruId, evet)
        return .result()
    }
}
#endif
