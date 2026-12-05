// SystemControls.swift
// System output volume + output devices (Core Audio), built-in display brightness
// (DisplayServices), and a media-key interceptor so volume/brightness keys are
// handled by the island instead of the system OSD.

import AppKit
import ApplicationServices
import CoreAudio
import AudioToolbox
import os

// MARK: - System volume

enum SystemAudio {
    fileprivate static let system = AudioObjectID(kAudioObjectSystemObject)

    fileprivate static func address(_ selector: AudioObjectPropertySelector,
                                    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                    _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    fileprivate static var defaultOutputAddress: AudioObjectPropertyAddress {
        address(kAudioHardwarePropertyDefaultOutputDevice)
    }
    fileprivate static var volumeAddress: AudioObjectPropertyAddress {
        address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    }
    fileprivate static var muteAddress: AudioObjectPropertyAddress {
        address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
    }

    static var defaultOutputDevice: AudioDeviceID? {
        var addr = defaultOutputAddress
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    private static func isSettable(_ a: AudioObjectPropertyAddress) -> Bool {
        guard let dev = defaultOutputDevice else { return false }
        var addr = a
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(dev, &addr),
              AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr else { return false }
        return settable.boolValue
    }

    static var canSetVolume: Bool { isSettable(volumeAddress) }
    static var canMute: Bool { isSettable(muteAddress) }

    static var volume: Float? {
        guard let dev = defaultOutputDevice else { return nil }
        var addr = volumeAddress
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectHasProperty(dev, &addr),
              AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    @discardableResult
    static func setVolume(_ v: Float) -> Bool {
        guard let dev = defaultOutputDevice else { return false }
        var addr = volumeAddress
        var value = Float32(max(0, min(1, v)))
        return AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }

    static var isMuted: Bool {
        guard let dev = defaultOutputDevice else { return false }
        var addr = muteAddress
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(dev, &addr),
              AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &value) == noErr else { return false }
        return value != 0
    }

    static func setMuted(_ muted: Bool) {
        guard let dev = defaultOutputDevice else { return }
        var addr = muteAddress
        var value = UInt32(muted ? 1 : 0)
        AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    // MARK: Output devices (used for AirPlay/output picking when Music isn't the player)

    struct OutputDevice { let id: AudioDeviceID; let name: String; let isDefault: Bool }

    static func outputDevices() -> [OutputDevice] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        let current = defaultOutputDevice

        return ids.compactMap { id in
            var streams = address(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }
            var nameAddr = address(kAudioObjectPropertyName)
            var name: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &nameSize, &name) == noErr,
                  let n = name.map({ $0.takeRetainedValue() as String }),
                  !n.hasPrefix("CADefaultDevice") else { return nil }
            return OutputDevice(id: id, name: n, isDefault: id == current)
        }
    }

    static func setDefaultOutput(_ id: AudioDeviceID) {
        var addr = defaultOutputAddress
        var dev = id
        AudioObjectSetPropertyData(system, &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &dev)
    }

    // MARK: Change listener (volume / mute / default device)

    final class Listener {
        private let handler: () -> Void
        private var device: AudioDeviceID?
        private var deviceAddresses: [AudioObjectPropertyAddress] = []
        private var deviceBlock: AudioObjectPropertyListenerBlock!
        private var defaultBlock: AudioObjectPropertyListenerBlock!

        init(_ handler: @escaping () -> Void) {
            self.handler = handler
            deviceBlock = { [weak self] _, _ in self?.handler() }
            defaultBlock = { [weak self] _, _ in
                self?.rebind()
                self?.handler()
            }
            var addr = SystemAudio.defaultOutputAddress
            AudioObjectAddPropertyListenerBlock(SystemAudio.system, &addr, .main, defaultBlock)
            rebind()
        }

        private func rebind() {
            if let device {
                for var a in deviceAddresses { AudioObjectRemovePropertyListenerBlock(device, &a, .main, deviceBlock) }
            }
            deviceAddresses = []
            device = SystemAudio.defaultOutputDevice
            guard let device else { return }
            var candidates = [SystemAudio.volumeAddress, SystemAudio.muteAddress]
            for ch: UInt32 in 0...2 {
                candidates.append(SystemAudio.address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput, ch))
            }
            for var a in candidates where AudioObjectHasProperty(device, &a) {
                if AudioObjectAddPropertyListenerBlock(device, &a, .main, deviceBlock) == noErr {
                    deviceAddresses.append(a)
                }
            }
        }
    }
}

// MARK: - Built-in display brightness (private DisplayServices framework)

enum DisplayBrightness {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getFn: GetFn? = lib.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
        .map { unsafeBitCast($0, to: GetFn.self) }
    private static let setFn: SetFn? = lib.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
        .map { unsafeBitCast($0, to: SetFn.self) }

    /// The built-in panel if there is one, else the main display.
    private static var display: CGDirectDisplayID {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        if CGGetOnlineDisplayList(8, &ids, &count) == .success {
            if let builtin = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) { return builtin }
        }
        return CGMainDisplayID()
    }

    static func get() -> Float? {
        guard let getFn else { return nil }
        var value: Float = 0
        return getFn(display, &value) == 0 ? value : nil
    }

    @discardableResult
    static func set(_ value: Float) -> Bool {
        guard let setFn else { return false }
        return setFn(display, max(0, min(1, value))) == 0
    }
}

// MARK: - Media keys

/// Intercepts the volume / mute / brightness keys (needs Accessibility permission).
/// When the handler returns true the key is swallowed, so the system OSD never appears.
final class MediaKeyTap {
    enum Key { case volumeUp, volumeDown, mute, brightnessUp, brightnessDown }

    /// (key, fineStep) -> handled
    var handler: (Key, Bool) -> Bool = { _, _ in false }
    /// Whether a key would be handled (used to also swallow the matching key-up).
    var canHandle: (Key) -> Bool = { _ in false }
    /// ⌘Space was pressed (passed through to Spotlight untouched).
    var onSpotlightHotkey: () -> Void = {}
    /// Microphone (dictation / Siri) key held down (true) or released (false).
    /// A quick tap is passed on unchanged so dictation keeps working.
    var onAssistantKey: (Bool) -> Void = { _ in }
    /// True once the tap is installed, i.e. the keys really are intercepted.
    var isActive: Bool { tap != nil }
    var onActivated: () -> Void = {}

    private let log = Logger(subsystem: "com.gng.MacNotch", category: "keys")
    private var tap: CFMachPort?
    private var retryTimer: Timer?

    // MARK: Microphone key

    /// Dictation / Siri key on Apple keyboards (F5 on recent MacBooks).
    private static let micKeyCodes: Set<Int64> = [176]
    private static let replayMarker: Int64 = 0x4D4E_4F54
    private var micDownAt: Date?
    private var micHoldWork: DispatchWorkItem?
    private var assistantActive = false

    private func handleMicKey(down: Bool, event: CGEvent) -> Unmanaged<CGEvent>? {
        if down {
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 || micDownAt != nil { return nil }
            log.notice("Mic key down")
            micDownAt = Date()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.micDownAt != nil else { return }
                self.assistantActive = true
                self.onAssistantKey(true)
            }
            micHoldWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
            return nil
        }
        micHoldWork?.cancel()
        micDownAt = nil
        if assistantActive {
            assistantActive = false
            DispatchQueue.main.async { self.onAssistantKey(false) }
        } else {
            replayTap(of: event)   // short press → normal dictation
        }
        return nil
    }

    private func replayTap(of event: CGEvent) {
        let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            e.setIntegerValueField(.eventSourceUserData, value: Self.replayMarker)
            e.post(tap: .cgSessionEventTap)
        }
    }

    func start() {
        if install() { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        let trusted = AXIsProcessTrusted()
        log.notice("Waiting for Accessibility permission to take over volume/brightness keys (trusted=\(trusted), app=\(Bundle.main.bundlePath, privacy: .public))")
        if !trusted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            if self?.install() == true { timer.invalidate() }
        }
    }

    private func install() -> Bool {
        guard tap == nil else { return true }
        // NX_SYSDEFINED (media keys) + key-down (only ⌘Space is looked at; everything passes through)
        let mask = CGEventMask(1 << 14) | CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            return Unmanaged<MediaKeyTap>.fromOpaque(refcon).takeUnretainedValue().handle(type, event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask,
                                           callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        tap = port
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        log.notice("Media key tap installed – system volume/brightness OSD suppressed")
        DispatchQueue.main.async { self.onActivated() }
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.replayMarker { return pass }
        if type == .keyDown || type == .keyUp {
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            // Assistant switched off: the mic key does what macOS normally does.
            if Self.micKeyCodes.contains(code), AppSettings.shared.assistantEnabled || micDownAt != nil {
                return handleMicKey(down: type == .keyDown, event: event)
            }
            if code >= 160, type == .keyDown { log.notice("Unhandled special key code \(code)") }
        }
        if type == .keyUp { return pass }
        if type == .keyDown {
            let flags = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
            if event.getIntegerValueField(.keyboardEventKeycode) == 49, flags == .maskCommand,
               event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                onSpotlightHotkey()
            }
            return pass
        }
        guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return pass }

        let data = ns.data1
        let code = (data & 0xFFFF_0000) >> 16
        let isDown = ((data & 0xFF00) >> 8) == 0xA
        let key: Key
        switch code {
        case 0: key = .volumeUp
        case 1: key = .volumeDown
        case 7: key = .mute
        case 2: key = .brightnessUp
        case 3: key = .brightnessDown
        default:
            if isDown { log.notice("Unhandled system key code \(code)") }
            return pass
        }

        if isDown {
            log.debug("Media key \(String(describing: key), privacy: .public) down")
            let fine = ns.modifierFlags.contains(.shift) && ns.modifierFlags.contains(.option)
            return handler(key, fine) ? nil : pass
        }
        return canHandle(key) ? nil : pass
    }
}
