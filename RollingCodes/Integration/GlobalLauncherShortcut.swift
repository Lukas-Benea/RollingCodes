import Carbon.HIToolbox
import AppKit
import RollingCodesCore
import SwiftUI

enum LauncherShortcutIssue: Error, Equatable {
    case conflict, unavailable, invalid

    var title: LocalizedStringKey {
        switch self {
        case .conflict: "This shortcut is already in use. Choose another combination."
        case .unavailable: "macOS could not register this shortcut. Choose another combination."
        case .invalid: "Choose a shortcut that is different from the app’s menu commands."
        }
    }
}

@MainActor
final class GlobalLauncherShortcut {
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private var generation: UInt32 = 0
    private var activeID: UInt32?
    private(set) var active: LauncherShortcut?
    var onPress: (() -> Void)?

    func register(_ shortcut: LauncherShortcut) -> LauncherShortcutIssue? {
        if active == shortcut { return nil }
        guard Self.keyCodes.contains(shortcut.keyCode) else { return .invalid }
        if shortcut.modifiers == .shiftCommand && [UInt32(kVK_ANSI_N), UInt32(kVK_ANSI_L)].contains(shortcut.keyCode) {
            return .invalid
        }
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userInfo in
                guard let event, let userInfo else { return OSStatus(eventNotHandledErr) }
                var hotKey = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
                guard status == noErr, hotKey.signature == GlobalLauncherShortcut.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let owner = Unmanaged<GlobalLauncherShortcut>.fromOpaque(userInfo).takeUnretainedValue()
                let id = hotKey.id
                Task { @MainActor in
                    if owner.activeID == id { owner.onPress?() }
                }
                return noErr
            }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { return .unavailable }
        }
        generation &+= 1
        let hotKey = EventHotKeyID(signature: Self.signature, id: generation)
        var replacement: EventHotKeyRef?
        let result = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers.carbonMask, hotKey,
                                         GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &replacement)
        guard result == noErr, let replacement else {
            return result == eventHotKeyExistsErr ? .conflict : .unavailable
        }
        unregister()
        registration = replacement
        active = shortcut
        activeID = generation
        return nil
    }

    func unregister() {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
        activeID = nil
        active = nil
    }

    func stop() {
        unregister()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        onPress = nil
    }

    nonisolated private static let signature: OSType = 0x52434C38
    static let keyCodes = [kVK_Space,
        kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G,
        kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N,
        kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U,
        kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z,
        kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
        kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12
    ].map(UInt32.init)

    static func keyTitle(_ code: UInt32, locale: Locale) -> String {
        if code == kVK_Space { return String(localized: LocalizedStringResource("Space Key", locale: locale)) }
        if let index = keyCodes.firstIndex(of: code), index >= 37 { return "F\(index - 36)" }
        if let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
           let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
            if let bytes = CFDataGetBytePtr(data) {
                let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
                var dead: UInt32 = 0
                var count = 0
                var output = [UniChar](repeating: 0, count: 8)
                let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead,
                    output.count, &count, &output)
                if status == noErr, count > 0 {
                    return String(decoding: output.prefix(count), as: UTF16.self).uppercased()
                }
            }
        }
        return String(code)
    }
}

private extension LauncherShortcut.Modifiers {
    var carbonMask: UInt32 {
        switch self {
        case .controlOption: UInt32(controlKey | optionKey)
        case .controlShift: UInt32(controlKey | shiftKey)
        case .controlCommand: UInt32(controlKey | cmdKey)
        case .optionCommand: UInt32(optionKey | cmdKey)
        case .shiftCommand: UInt32(shiftKey | cmdKey)
        case .controlOptionShift: UInt32(controlKey | optionKey | shiftKey)
        case .controlOptionCommand: UInt32(controlKey | optionKey | cmdKey)
        }
    }
}
