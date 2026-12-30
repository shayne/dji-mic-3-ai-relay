import AppKit
import CoreAudio
import IOKit.hid

// Observe physical changes without opening any audio streams.
final class Audio {
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var previous: String?
    private var claimed: AudioDeviceID?
    var changed: (() -> Void)?
    var prefer: Bool {
        get { !UserDefaults.standard.bool(forKey: "manualInput") }
        set {
            UserDefaults.standard.set(!newValue, forKey: "manualInput")
            if newValue { reconcile(force: true) } else { restore() }
        }
    }
    private func property(_ key: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(
            mSelector: key, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
    }
    private func name(_ id: AudioDeviceID, _ key: AudioObjectPropertySelector) -> String? {
        var p = property(key)
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let result = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &p, 0, nil, &size, $0)
        }
        return result == noErr ? value as String? : nil
    }
    private func uid(_ id: AudioDeviceID) -> String? { name(id, kAudioDevicePropertyDeviceUID) }
    private var devices: [AudioDeviceID] {
        var p = property(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &p, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &p, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }
    var receiver: AudioDeviceID? {
        devices.first { id in
            guard name(id, kAudioObjectPropertyName) == "Wireless Mic Rx",
                name(id, kAudioObjectPropertyManufacturer)?.hasPrefix("DJI") == true
            else { return false }
            var streams = property(kAudioDevicePropertyStreams)
            var size: UInt32 = 0
            streams.mScope = kAudioObjectPropertyScopeInput
            return AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &size) == noErr && size > 0
        }
    }
    var current: AudioDeviceID {
        var p = property(kAudioHardwarePropertyDefaultInputDevice)
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        _ = AudioObjectGetPropertyData(system, &p, 0, nil, &size, &id)
        return id
    }
    private func select(_ id: AudioDeviceID) -> Bool {
        var p = property(kAudioHardwarePropertyDefaultInputDevice)
        var value = id
        return AudioObjectSetPropertyData(
            system, &p, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &value) == noErr
    }
    func start() {
        var devices = property(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(system, &devices, .main) { [weak self] _, _ in
            self?.reconcile()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.reconcile() }
        }
        var input = property(kAudioHardwarePropertyDefaultInputDevice)
        AudioObjectAddPropertyListenerBlock(system, &input, .main) { [weak self] _, _ in self?.changed?() }
        reconcile()
    }
    func reconcile(force: Bool = false) {
        defer { changed?() }
        guard let rx = receiver else {
            restore()
            return
        }
        guard prefer || force, claimed != rx || force else { return }
        let old = current
        if old != rx {
            guard old != 0, let source = uid(old), select(rx) else { return }
            previous = source
        }
        claimed = rx
    }
    func restore() {
        defer {
            previous = nil
            claimed = nil
            changed?()
        }
        guard let previous, let old = devices.first(where: { uid($0) == previous }),
            current == claimed || (receiver == nil && current == 0)
        else { return }
        _ = select(old)
    }
}

final class Button {
    private var manager: IOHIDManager?
    var pressed: ((TimeInterval) -> Void)?
    var edge: ((Bool, TimeInterval) -> Void)?
    var changed: (() -> Void)?
    private(set) var state = "Waiting for receiver"
    private var last: TimeInterval = -.infinity
    private var down = false
    private static let seize = IOOptionBits(kIOHIDOptionsTypeSeizeDevice)
    static func matches(page: UInt32, usage: UInt32) -> Bool { page == 12 && usage == 233 }
    func start() {
        guard manager == nil else { return }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        let match: [String: Int] = [
            "VendorID": 0x2ca3, "ProductID": 0x4015, "PrimaryUsagePage": 12, "PrimaryUsage": 1,
        ]
        IOHIDManagerSetDeviceMatching(m, match as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(
            m,
            { ptr, result, _, _ in
                let me = Unmanaged<Button>.fromOpaque(ptr!).takeUnretainedValue()
                me.connected(result)
            }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(
            m,
            { ptr, _, _, _ in
                let me = Unmanaged<Button>.fromOpaque(ptr!).takeUnretainedValue()
                me.down = false
                me.state = "Waiting for receiver"
                me.changed?()
            }, ctx)
        IOHIDManagerRegisterInputValueCallback(
            m,
            { ptr, result, _, value in
                guard result == kIOReturnSuccess else { return }
                let element = IOHIDValueGetElement(value)
                guard
                    Button.matches(
                        page: IOHIDElementGetUsagePage(element), usage: IOHIDElementGetUsage(element))
                else { return }
                let me = Unmanaged<Button>.fromOpaque(ptr!).takeUnretainedValue()
                // Associate the meter window with the original HID edge, even if
                // the main run loop was busy before it delivered the callback.
                let timestamp = IOHIDValueGetTimeStamp(value)
                let current = mach_absolute_time()
                var scale = mach_timebase_info_data_t()
                mach_timebase_info(&scale)
                let age = Double(current &- timestamp) * Double(scale.numer) / Double(scale.denom) * 1e-9
                me.input(IOHIDValueGetIntegerValue(value) != 0, age: age)
            }, ctx)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        manager = m
        let result = IOHIDManagerOpen(m, Self.seize)
        if result != kIOReturnSuccess { connected(result) }
    }
    func stop() {
        if let m = manager {
            IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(m, Self.seize)
        }
        manager = nil
        down = false
        state = "Button paused"
    }
    private func connected(_ result: IOReturn) {
        down = false
        state =
            result == kIOReturnSuccess
            ? "Button connected" : "Button unavailable (\(String(result, radix:16)))"
        changed?()
    }
    func input(_ high: Bool, age: TimeInterval = 0) {
        defer { down = high }
        let now = ProcessInfo.processInfo.systemUptime
        if high != down { edge?(high, now - age) }
        guard high, !down, now - last > 0.35 else { return }
        last = now
        pressed?(now - age)
    }
}
