import AppKit
import Carbon

struct Shortcut: Equatable {
    let code: Int
    let flags: NSEvent.ModifierFlags
    let name: String, equivalent: String
    init(code: Int, flags: NSEvent.ModifierFlags) {
        self.code = code; self.flags = flags
        (name, equivalent) = Self.key(code)
    }

    static let standard = Shortcut(code: kVK_Space, flags: .option)
    static var saved: Shortcut {
        guard let value = UserDefaults.standard.dictionary(forKey: "shortcut") as? [String: Int],
              let code = value["keyCode"], let flags = value["modifiers"] else { return .standard }
        return Shortcut(code: code, flags: .init(rawValue: UInt(flags)))
    }
    func save() {
        UserDefaults.standard.set(["keyCode": code, "modifiers": Int(flags.rawValue)], forKey: "shortcut")
    }

    private static let functions = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                                    kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    static func read(_ event: NSEvent) -> Shortcut? {
        let code = Int(event.keyCode)
        if code == kVK_Delete || code == kVK_ForwardDelete { return .standard }
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        guard !flags.subtracting(.shift).isEmpty || functions.contains(code) else { return nil }
        let shortcut = Shortcut(code: code, flags: flags)
        return shortcut.equivalent.isEmpty ? nil : shortcut
    }

    private typealias Modifier = (flag: NSEvent.ModifierFlags, mask: Int, symbol: String, name: LocalizedStringResource)
    private static let order: [Modifier] = [
        (.control, controlKey, "⌃", "Control"), (.option, optionKey, "⌥", "Option"),
        (.shift, shiftKey, "⇧", "Shift"), (.command, cmdKey, "⌘", "Command key")
    ]
    private var modifiers: [Modifier] { Self.order.filter { flags.contains($0.flag) } }
    var carbonFlags: UInt32 { UInt32(modifiers.reduce(0) { $0 | $1.mask }) }
    var symbols: [String] { modifiers.map { $0.symbol } }
    var label: String { (symbols + [name]).joined(separator: " ") }
    var spoken: String { (modifiers.map { String(localized: $0.name) } + [name]).joined(separator: " ") }

    private static func key(_ code: Int) -> (String, String) {
        func special(_ name: LocalizedStringResource, _ key: NSEvent.SpecialKey) -> (String, String) {
            (String(localized: name), String(key.unicodeScalar))
        }
        switch code {
        case kVK_Space: return (String(localized: "Space"), " ")
        case kVK_Return: return special("Return", .carriageReturn)
        case kVK_ANSI_KeypadEnter: return special("Enter", .enter)
        case kVK_Tab: return special("Tab", .tab)
        case kVK_LeftArrow: return special("Left Arrow", .leftArrow)
        case kVK_RightArrow: return special("Right Arrow", .rightArrow)
        case kVK_UpArrow: return special("Up Arrow", .upArrow)
        case kVK_DownArrow: return special("Down Arrow", .downArrow)
        case kVK_Home: return special("Home", .home)
        case kVK_End: return special("End", .end)
        case kVK_PageUp: return special("Page Up", .pageUp)
        case kVK_PageDown: return special("Page Down", .pageDown)
        default: break
        }
        if let i = Self.functions.firstIndex(of: code) {
            let scalar = NSEvent.SpecialKey.f1.unicodeScalar.value + UInt32(i)
            return ("F\(i + 1)", String(Unicode.Scalar(scalar)!))
        }
        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return ("", "") }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        defer { withExtendedLifetime(data) {} }
        let layout = UnsafeRawPointer(CFDataGetBytePtr(data)!).assumingMemoryBound(to: UCKeyboardLayout.self)
        var state: UInt32 = 0, count = 0, chars = [UniChar](repeating: 0, count: 8)
        let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                    OptionBits(1 << kUCKeyTranslateNoDeadKeysBit), &state, chars.count, &count, &chars)
        guard status == noErr else { return ("", "") }
        let text = String(decoding: chars.prefix(count), as: UTF16.self)
        return (text.uppercased(), text)
    }
}
