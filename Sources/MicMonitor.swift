import Foundation

// All I/O, clock alignment and level history belong to this serial queue.
// The main thread only sees membership changes and one result per HID tap.
final class MicMonitor {
    private let queue = DispatchQueue(label: "MicRelay.receiver", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var usb: OpaquePointer?
    private var buffer = [UInt8](repeating: 0, count: 512)
    private var frames = ReceiverFrames()
    private var history = MeterHistory()
    private var clock: UInt16?
    private var aligned = 0.0
    private var lastDrain = 0.0
    private var reported = MicState.checking
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    // Main-thread lifetime. Discard callbacks from a previous receiver or profile.
    private var generation = 0
    private var enabled = false
    var changed: ((MicState) -> Void)?

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        generation += 1
        let id = generation
        queue.async { [self] in
            self.close()
            self.reported = .checking
            guard value else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.setEventHandler { [weak self] in self?.poll(id) }
            self.timer = timer
            timer.resume()
            self.poll(id)
        }
    }

    func shutdown() {
        generation += 1
        queue.sync { close() }
    }

    func identify(at tap: Double, completion: @escaping (TapSource) -> Void) {
        let id = generation
        queue.async(qos: .userInitiated) {
            let source: TapSource
            if self.timer != nil, self.now - tap <= 0.12, self.poll(id), self.now - tap <= 0.12 {
                source = self.history.classify(at: tap)
            } else {
                source = .uncertain
            }
            DispatchQueue.main.async {
                guard id == self.generation else { return }
                completion(source)
            }
        }
    }

    private func close() {
        timer?.cancel()
        timer = nil
        disconnect()
    }

    private func disconnect() {
        if let usb { relay_close(usb) }
        usb = nil
        frames = ReceiverFrames()
        history = MeterHistory()
        clock = nil
    }

    @discardableResult
    private func poll(_ id: Int) -> Bool {
        if usb == nil { usb = relay_open() }
        let ok = usb.map { drain($0) } ?? false
        if !ok { disconnect() }
        let next = ok ? history.state : .unavailable
        if reported != next {
            reported = next
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == id else { return }
                self.changed?(next)
            }
        }
        // A longer gap overflows the receiver's FIFO. A tap preempts this wait.
        timer?.schedule(deadline: .now() + (ok ? 2.45 : 12), leeway: .milliseconds(100))
        return ok
    }

    private func drain(_ usb: OpaquePointer) -> Bool {
        let start = now
        if start - lastDrain > 3.3 {
            clock = nil
            history = MeterHistory()
        }
        defer { lastDrain = now }
        if clock != nil, start - aligned < 0.11 { return true }
        // At startup the FIFO may hold several seconds of old data.
        // Wait for a live transfer before trusting the 16-bit millisecond clock.
        for _ in 0..<32 {
            let before = now
            let n = relay_read(usb, &buffer, 512)
            let received = now
            guard n > 0 else { return false }
            let live = received - before > 0.012
            frames.consume(buffer.prefix(Int(n))) { tick, payload in
                if let previous = clock {
                    let elapsed = Double(tick &- previous) * 0.001
                    aligned = min(received, aligned + elapsed)
                    if elapsed > 0.5 && history.state != .none {
                        history = MeterHistory()
                    }
                } else if live {
                    aligned = received
                } else {
                    return
                }
                clock = tick
                history.observe(payload, at: aligned)
            }
            if clock != nil && received - aligned < (history.state == .none ? 0.51 : 0.115) { return true }
            if received - start > 0.75 { break }
        }
        return false
    }
}
