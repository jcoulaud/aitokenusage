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

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, info in
                guard let info else { return OSStatus(eventNotHandledErr) }
                let hotKey = Unmanaged<HotKey>.fromOpaque(info).takeUnretainedValue()
                // Carbon delivers hot keys on the main thread.
                MainActor.assumeIsolated { hotKey.action() }
                return noErr
            }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    /// Replaces the shortcut; `.off` removes it. False when another app
    /// holds the shortcut.
    func register(_ shortcut: GlobalShortcut) -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard let keys = shortcut.keys else { return true }
        // "AITU", the app's hot key signature.
        let id = EventHotKeyID(signature: 0x4149_5455, id: 1)
        return RegisterEventHotKey(keys.code, keys.modifiers, id, GetApplicationEventTarget(), 0, &hotKey) == noErr
    }
}
