import AppKit
import Carbon

struct RecordingShortcut: Codable, Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let key: String

    static let initial = Self(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | shiftKey), key: "Space")

    var label: String {
        var symbols = ""
        for (flag, symbol) in [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        where modifiers & UInt32(flag) != 0 {
            symbols += symbol
        }
        return symbols + key
    }

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard !flags.intersection([.control, .option, .command]).isEmpty else { return nil }
        let modifiers = Self.carbonModifiers(flags)
        let key: String
        switch Int(event.keyCode) {
        case kVK_Space: key = "Space"
        case kVK_Return: key = "Return"
        case kVK_Tab: key = "Tab"
        case kVK_LeftArrow: key = "←"
        case kVK_RightArrow: key = "→"
        case kVK_UpArrow: key = "↑"
        case kVK_DownArrow: key = "↓"
        default:
            guard let character = (event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers), character.count == 1,
                  let first = character.first, first.isLetter || first.isNumber || first.isPunctuation else { return nil }
            key = character.uppercased()
        }
        self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers, key: key)
    }
    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        let pairs = [(NSEvent.ModifierFlags.control, controlKey), (.option, optionKey),
                     (.shift, shiftKey), (.command, cmdKey)]
        return pairs.reduce(0) { bits, pair in flags.contains(pair.0) ? bits | UInt32(pair.1) : bits }
    }

}

enum CaptureMode: String, CaseIterable, Identifiable {
    case hold
    case toggle

    var id: Self { self }
    var label: String { self == .hold ? "Hold to record" : "Press to toggle" }
}

@MainActor
final class GlobalShortcut {
    private var handler: EventHandlerRef?
    private var reference: EventHotKeyRef?
    private var shortcut: RecordingShortcut?
    private var activeID: UInt32 = 0
    private var pressed = false
    private var localMonitor: Any?
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?

    func set(_ value: RecordingShortcut) -> Bool {
        guard shortcut != value || reference == nil else { return true }
        guard let dispatcher = GetEventDispatcherTarget() else { return false }
        if handler == nil {
            var events = [
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
            ]
            let status = InstallEventHandler(dispatcher, { _, event, info in
                guard let event, let info else { return OSStatus(eventNotHandledErr) }
                var hotkey = EventHotKeyID()
                let status = GetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
                                               nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkey)
                guard status == noErr else { return status }
                let owner = Unmanaged<GlobalShortcut>.fromOpaque(info).takeUnretainedValue()
                let kind = GetEventKind(event)
                return MainActor.assumeIsolated { owner.received(hotkey, kind: kind) }
            }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { return false }
        }

        let nextID = activeID &+ 1
        var next: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: 0x564e4f54, id: nextID)
        guard RegisterEventHotKey(value.keyCode, value.modifiers, identifier, dispatcher, 0, &next) == noErr,
              let next else { return false }
        if let reference { UnregisterEventHotKey(reference) }
        reference = next
        shortcut = value
        activeID = nextID
        pressed = false
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                guard let self, self.reference != nil, let shortcut = self.shortcut,
                      UInt32(event.keyCode) == shortcut.keyCode else { return event }
                if event.type == .keyUp {
                    guard self.pressed else { return event }
                    self.deliver(pressed: false)
                    return nil
                }
                guard RecordingShortcut.carbonModifiers(event.modifierFlags) == shortcut.modifiers else { return event }
                if !event.isARepeat { self.deliver(pressed: true) }
                return nil
            }
        }
        return true
    }

    func suspend() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        pressed = false
    }

    func remove() {
        suspend()
        if let handler { RemoveEventHandler(handler) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
        reference = nil
        handler = nil
        shortcut = nil
        pressed = false
    }

    private func received(_ key: EventHotKeyID, kind: UInt32) -> OSStatus {
        guard key.signature == 0x564e4f54, key.id == activeID else { return OSStatus(eventNotHandledErr) }
        if kind == UInt32(kEventHotKeyPressed) { deliver(pressed: true) }
        if kind == UInt32(kEventHotKeyReleased) { deliver(pressed: false) }
        return noErr
    }

    private func deliver(pressed next: Bool) {
        guard pressed != next else { return }
        pressed = next
        if next { onPress?() } else { onRelease?() }
    }
}
