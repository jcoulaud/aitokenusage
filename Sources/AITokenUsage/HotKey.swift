import AppKit
import Carbon.HIToolbox

/// A shortcut that opens the popover from any app: a key pressed with ⌃
/// or ⌥, or with ⌘ and ⇧, so it never takes an app's own ⌘ shortcut.
struct GlobalShortcut: Codable, Equatable {
    /// The Carbon key code.
    let keyCode: UInt32
    /// Carbon's modifier flags.
    let modifiers: UInt32
    /// The key as the keyboard labeled it when the shortcut was recorded, such as "U".
    let key: String

    /// ⌃⌥U, the shortcut the first versions offered.
    static let controlOptionU = GlobalShortcut(keyCode: UInt32(kVK_ANSI_U), modifiers: UInt32(controlKey | optionKey), key: "U")

    /// "⌃⌥⌘U", in the order macOS menus show modifiers.
    var title: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// The shortcut `event` presses, or nil when its modifiers cannot make one.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.control) || flags.contains(.option) || flags.isSuperset(of: [.command, .shift]) else { return nil }
        let carbon: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        keyCode = UInt32(event.keyCode)
        modifiers = UInt32(carbon.filter { flags.contains($0.0) }.reduce(0) { $0 | $1.1 })
        key =
            Self.keyNames[Int(event.keyCode)] ?? event.charactersIgnoringModifiers.map { $0.uppercased() }.flatMap { $0.isEmpty ? nil : $0 }
            ?? "Key \(event.keyCode)"
    }

    /// The keys whose character is blank or a private code, by key code.
    private static let keyNames: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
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

    /// Replaces the shortcut; nil removes it. False when another app
    /// holds the shortcut or the app cannot receive hot keys.
    func register(_ shortcut: GlobalShortcut?) -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard let shortcut else { return true }
        guard handlesKeys else { return false }
        let id = EventHotKeyID(signature: "AITU".utf8.reduce(0) { $0 << 8 | OSType($1) }, id: 1)
        return RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &hotKey) == noErr
    }
}
