import Carbon.HIToolbox

/// The shortcuts that open the popover from any app.
enum GlobalShortcut: String, CaseIterable, Identifiable {
    case off
    case optionCommandU
    case controlOptionU
    case controlOptionCommandU

    var id: Self { self }

    var title: String {
        switch self {
        case .off: "Off"
        case .optionCommandU: "⌥⌘U"
        case .controlOptionU: "⌃⌥U"
        case .controlOptionCommandU: "⌃⌥⌘U"
        }
    }

    /// The Carbon key code and modifiers, or nil when off.
    fileprivate var keys: (code: UInt32, modifiers: UInt32)? {
        let u = UInt32(kVK_ANSI_U)
        switch self {
        case .off: return nil
        case .optionCommandU: return (u, UInt32(optionKey | cmdKey))
        case .controlOptionU: return (u, UInt32(controlKey | optionKey))
        case .controlOptionCommandU: return (u, UInt32(controlKey | optionKey | cmdKey))
        }
    }
}

/// A system-wide shortcut through Carbon's hot keys, which need no
/// Accessibility permission. The app keeps it for its lifetime.
@MainActor
final class HotKey {
    private let action: @MainActor () -> Void
    private var hotKey: EventHotKeyRef?
    /// False when Carbon refused the handler, so no shortcut can work.
    private var handlesKeys = false

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        handlesKeys =
            InstallEventHandler(
                GetApplicationEventTarget(),
                { _, _, info in
                    guard let info else { return OSStatus(eventNotHandledErr) }
                    let hotKey = Unmanaged<HotKey>.fromOpaque(info).takeUnretainedValue()
                    // Carbon delivers hot keys on the main thread.
                    MainActor.assumeIsolated { hotKey.action() }
                    return noErr
                }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil) == noErr
    }

    /// Replaces the shortcut; `.off` removes it. False when another app
    /// holds the shortcut or the app cannot receive hot keys.
    func register(_ shortcut: GlobalShortcut) -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard let keys = shortcut.keys else { return true }
        guard handlesKeys else { return false }
        let id = EventHotKeyID(signature: "AITU".utf8.reduce(0) { $0 << 8 | OSType($1) }, id: 1)
        return RegisterEventHotKey(keys.code, keys.modifiers, id, GetApplicationEventTarget(), 0, &hotKey) == noErr
    }
}
