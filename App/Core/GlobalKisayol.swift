import Carbon.HIToolbox
import Foundation

/// Sistem genelinde kısayol (varsayılan ⌥Space). Carbon hot key API'si erişilebilirlik izni istemez.
final class GlobalKisayol {
    static let shared = GlobalKisayol()
    var eylem: (() -> Void)?
    private(set) var kayitli = false
    private var ref: EventHotKeyRef?
    private var isleyici: EventHandlerRef?

    func kaydet(tus: Int = kVK_Space, degistirici: Int = optionKey) {
        if isleyici == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { GlobalKisayol.shared.eylem?() }
                return noErr
            }, 1, &spec, nil, &isleyici)
        }
        if let ref { UnregisterEventHotKey(ref) }
        let id = EventHotKeyID(signature: OSType(0x4D41_5353), id: 1)  // "MASS"
        let durum = RegisterEventHotKey(UInt32(tus), UInt32(degistirici), id, GetApplicationEventTarget(), 0, &ref)
        kayitli = durum == noErr
    }
}
