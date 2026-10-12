import Carbon.HIToolbox
import Foundation

/// Sistem genelinde kısayollar. Carbon hot key API'si erişilebilirlik izni istemez.
/// 1: ⌥Space → hızlı soru · 2: ⌥⇧Space → konuşarak sor
final class GlobalKisayol {
    static let shared = GlobalKisayol()
    private var eylemler: [UInt32: () -> Void] = [:]
    private var refler: [UInt32: EventHotKeyRef] = [:]
    private var isleyici: EventHandlerRef?

    var kayitli: Bool { refler[1] != nil }
    var dikteKayitli: Bool { refler[2] != nil }

    @discardableResult
    func kaydet(id: UInt32, tus: Int, degistirici: Int, eylem: @escaping () -> Void) -> Bool {
        if isleyici == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, olay, _ in
                var hk = EventHotKeyID()
                GetEventParameter(olay, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
                let id = hk.id
                DispatchQueue.main.async { GlobalKisayol.shared.eylemler[id]?() }
                return noErr
            }, 1, &spec, nil, &isleyici)
        }
        if let eski = refler[id] { UnregisterEventHotKey(eski); refler[id] = nil }
        var ref: EventHotKeyRef?
        let hkId = EventHotKeyID(signature: OSType(0x4D41_5353), id: id)  // "MASS"
        guard RegisterEventHotKey(UInt32(tus), UInt32(degistirici), hkId, GetApplicationEventTarget(), 0, &ref) == noErr,
              let ref else { return false }
        refler[id] = ref
        eylemler[id] = eylem
        return true
    }
}
