import AppKit
import Carbon.HIToolbox

/// System-wide keyboard shortcuts. These work from any app and need no extra permission.
@MainActor
enum HotKeys {
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var references: [UInt32: EventHotKeyRef] = [:]
    private static var installed = false

    /// Control-Option-Command, chosen because almost nothing else uses it.
    nonisolated static let modifiers = controlKey | optionKey | cmdKey
    static let recordLabel = "⌃⌥⌘R"
    static let pauseLabel = "⌃⌥⌘P"
    static let drawLabel = "⌃⌥⌘A"

    static func register(id: UInt32, keyCode: Int, modifiers: Int = HotKeys.modifiers, handler: @escaping () -> Void) {
        if !installed {
            installed = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hotKey = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
                let id = hotKey.id
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { HotKeys.handlers[id]?() }
                }
                return noErr
            }, 1, &spec, nil, nil)
        }
        unregister(id: id)
        handlers[id] = handler
        var reference: EventHotKeyRef?
        RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers),
                            EventHotKeyID(signature: OSType(0x5343_524E), id: id),
                            GetApplicationEventTarget(), 0, &reference)
        references[id] = reference
    }

    static func unregister(id: UInt32) {
        handlers[id] = nil
        if let reference = references.removeValue(forKey: id) { UnregisterEventHotKey(reference) }
    }
}
