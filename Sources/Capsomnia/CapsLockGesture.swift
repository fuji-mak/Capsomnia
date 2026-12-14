import AppKit
import Carbon
import IOKit.hidsystem

// Remap only the internal keyboard. The Carbon F18 shortcut itself is global.
enum CapsLockMapping {
    static let capsLock = 0x700000039
    static let f18 = 0x70000006D
    static let source = "HIDKeyboardModifierMappingSrc"
    static let destination = "HIDKeyboardModifierMappingDst"
    static let property = "UserKeyMapping" as CFString
    static let pair = [source: capsLock, destination: f18]

    static func addingMapping(to existing: [[String: Int]], restoring: Bool) -> [[String: Int]]? {
        if restoring && existing.contains(pair) { return existing }
        // Never take ownership of an existing mapping, even an identical one.
        guard !existing.contains(where: {
            $0[source] == capsLock || $0[source] == f18 || $0[destination] == f18
        }) else { return nil }
        return existing + [pair]
    }

    static func update(enabled: Bool, restoring: Bool = false) -> Bool {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else {
            return false
        }
        let keyboards = services.filter {
            IOHIDServiceClientConformsTo($0, 1, 6) != 0 &&
            IOHIDServiceClientCopyProperty($0, "Built-In" as CFString) as? Bool == true
        }
        // Avoid partial changes on machines with ambiguous keyboard services.
        guard keyboards.count == 1, let keyboard = keyboards.first else { return false }
        let value = IOHIDServiceClientCopyProperty(keyboard, property)
        guard value == nil || value is [[String: Int]] else { return false }
        let existing = value as? [[String: Int]] ?? []
        let updated: [[String: Int]]
        if enabled {
            guard let next = addingMapping(to: existing, restoring: restoring) else { return false }
            updated = next
        } else {
            updated = existing.filter { $0 != pair }
        }
        if existing == updated { return true }
        guard IOHIDServiceClientSetProperty(keyboard, property, updated as CFArray) else { return false }
        let actual = IOHIDServiceClientCopyProperty(keyboard, property) as? [[String: Int]] ?? []
        if actual.contains(pair) == enabled { return true }
        if enabled {
            _ = IOHIDServiceClientSetProperty(keyboard, property, existing as CFArray)
        }
        return false
    }
}

private func sourceID(_ source: TISInputSource) -> String? {
    guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
    return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
}

private func availableSources() -> [TISInputSource] {
    let filter = [kTISPropertyInputSourceIsSelectCapable as String: true]
    return TISCreateInputSourceList(filter as CFDictionary, false).takeRetainedValue() as? [TISInputSource] ?? []
}

private let abc = "com.apple.keylayout.ABC"
private let pinyin = "com.apple.inputmethod.SCIM.ITABC"

private func switchLanguage() -> Bool {
    let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    let target = sourceID(current) == pinyin ? abc : pinyin
    guard let next = availableSources().first(where: { sourceID($0) == target }) else {
        return false
    }
    return TISSelectInputSource(next) == noErr
}

struct CapsLockPress {
    enum Action { case toggleAwake, switchInput }
    static let threshold = 0.5
    private(set) var started: TimeInterval?
    private var alreadyToggled = false

    mutating func begin(at time: TimeInterval) -> Bool {
        guard started == nil else { return false }
        started = time
        return true
    }

    mutating func hold() -> Action? {
        guard started != nil, !alreadyToggled else { return nil }
        alreadyToggled = true
        return .toggleAwake
    }

    mutating func release(at time: TimeInterval) -> Action? {
        defer { self = CapsLockPress() }
        guard let started, !alreadyToggled else { return nil }
        return time - started >= Self.threshold ? .toggleAwake : .switchInput
    }
}

final class CapsLockGesture {
    static let hotKeyID = EventHotKeyID(signature: 0x4350534D, id: 2)
    private var hotKey: EventHotKeyRef?
    private var timer: Timer?
    private var press = CapsLockPress()
    private(set) var active = false
    var onHold: (() -> Void)?
    var onError: ((String) -> Void)?

    func start() -> Bool {
        if hotKey == nil {
            let ids = Set(availableSources().compactMap(sourceID))
            guard ids.contains(abc), ids.contains(pinyin) else {
                onError?("Enable both ABC and Simplified Pinyin before starting tap/hold")
                return false
            }
            let status = RegisterEventHotKey(UInt32(kVK_F18), 0, Self.hotKeyID,
                                             GetApplicationEventTarget(), 0, &hotKey)
            guard status == noErr else {
                onError?("F18 registration failed \(status)")
                return false
            }
        }
        guard CapsLockMapping.update(enabled: true, restoring: active) else {
            onError?("Built-in Caps Lock mapping unavailable")
            stop()
            return false
        }
        active = true
        return true
    }

    func stop() {
        cancelPress()
        if active && !CapsLockMapping.update(enabled: false) {
            onError?("Could not remove Caps Lock mapping")
        }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        active = false
    }

    func cancelPress() {
        timer?.invalidate()
        timer = nil
        press = CapsLockPress()
    }

    func handle(down: Bool, at time: TimeInterval) {
        guard active else { return }
        if down {
            guard press.begin(at: time) else { return }
            let timer = Timer(timeInterval: CapsLockPress.threshold, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.perform(self.press.hold())
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else {
            timer?.invalidate()
            timer = nil
            perform(press.release(at: time))
        }
    }

    private func perform(_ action: CapsLockPress.Action?) {
        switch action {
        case .toggleAwake: onHold?()
        case .switchInput:
            if !switchLanguage() { onError?("ABC or Simplified Pinyin unavailable") }
        case nil: break
        }
    }
}
