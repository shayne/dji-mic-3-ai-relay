import Foundation

enum Mic: String {
    case a = "A"
    case b = "B"
}
enum MicState: Equatable {
    case disabled, checking, unavailable, none
    case one(Int)
    case both

    var label: String {
        switch self {
        case .disabled: return "Button connected"
        case .checking: return "Checking mics…"
        case .unavailable: return "Mic detection unavailable"
        case .none: return "Waiting for a mic"
        case .one: return "One mic connected"
        case .both: return "Two mics connected"
        }
    }
}

enum TapSource: Equatable {
    case solo
    case transmitter(Int)
    case uncertain
}

// V2 receiver status frames. A USB transfer can contain part of a frame
// or several frames. Keep the receiver clock, never the USB delivery time.
struct ReceiverFrames {
    private var bytes = [UInt8]()
    mutating func consume(_ input: ArraySlice<UInt8>, emit: (UInt16, ArraySlice<UInt8>) -> Void) {
        bytes.append(contentsOf: input)
        var p = 0
        defer { bytes.removeFirst(p) }
        while p + 4 <= bytes.count {
            let n = Int(bytes[p + 1]) + Int(bytes[p + 2] & 3) * 256
            guard bytes[p] == 0x55, bytes[p + 2] >> 2 == 1, (13...512).contains(n) else {
                p += 1
                continue
            }
            guard p + n <= bytes.count else { break }
            let frame = bytes[p..<(p + n)]
            var crc: UInt16 = 0x3692
            for byte in frame {
                crc ^= UInt16(byte)
                for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0x8408) }
            }
            guard crc == 0 else {
                p += 1
                continue
            }
            if bytes[p + 9] == 0x5b,
                (n == 14 && bytes[p + 10] == 4) || (n >= 22 && bytes[p + 10] == 3 && bytes[p + 11] == 3)
            {
                let clock = UInt16(bytes[p + 6]) | UInt16(bytes[p + 7]) << 8
                emit(clock, bytes[(p + min(14, n - 2))..<(p + n - 2)])
            }
            p += n
        }
    }
}

struct MeterHistory {
    private struct Sample {
        let time: Double
        let x, y: Double
        var difference: Double { x - y }
    }
    private var samples = [Sample]()
    private var presses = [Double]()
    private(set) var state = MicState.checking
    private var since = 0.0
    private var last = -Double.infinity

    // The slots stay numbered even if TX1 is in its charging case.
    mutating func observe(_ records: ArraySlice<UInt8>, at time: Double) {
        var records = records
        guard let tag = records.first, tag == 5 || tag == 3 else { return }
        var levels = [Int: UInt8]()
        while !records.isEmpty {
            let i = records.startIndex
            guard records.count >= 6 else { return }
            let size = Int(records[i + 5])
            guard records.count >= 6 + size else { return }
            let slot = Int(records[i + 1])
            if tag == 5 || records[i] == 2 {
                guard records[i] == (tag == 5 ? 5 : 2), (1...2).contains(slot),
                    size == (tag == 5 ? 1 : 26), levels[slot] == nil
                else {
                    self = MeterHistory()
                    return
                }
                levels[slot] = records[i + 6]
            }
            records = records.dropFirst(6 + size)
        }
        let next: MicState = levels.count == 2 ? .both : levels.keys.first.map(MicState.one) ?? .none
        if state != next || time - last > 0.18 || time < last - 0.01 {
            samples.removeAll(keepingCapacity: true)
            presses.removeAll(keepingCapacity: true)
            since = time
            state = next
        }
        last = time
        guard tag == 5, let x = levels[1], let y = levels[2] else { return }
        if samples.count >= 32 { samples.removeFirst() }
        samples.append(Sample(time: time, x: Double(x), y: Double(y)))
    }

    mutating func classify(at tap: Double) -> TapSource {
        // Never guess during a transition, on stale input, or across a dropout.
        guard tap - last < 0.18, last - tap < 0.18, tap - since >= 0.65 else { return .uncertain }
        if case .one = state { return .solo }
        guard state == .both else { return .uncertain }
        presses.removeAll { tap - $0 > 2.5 }
        defer { presses.append(tap) }

        // DJI delivers the shutter key after the mechanical press. Reject
        // continuous level differences (gain/placement) and isolated spikes.
        let hit = samples.filter { (0.252..<0.640).contains(tap - $0.time) }
        let background = samples.filter { sample in
            (0.73..<2.5).contains(tap - sample.time)
                && !presses.contains { (0.21..<0.73).contains($0 - sample.time) }
        }.map(\.difference)
        guard hit.count >= 3, background.count >= 5 else { return .uncertain }
        func median(_ values: [Double]) -> Double {
            let v = values.sorted()
            return (v[v.count / 2] + v[(v.count - 1) / 2]) / 2
        }
        let bias = median(background)
        let noise = median(background.map { abs($0 - bias) })
        let peak = hit.map(\.x).max()! - hit.map(\.y).max()!
        let mean = hit.map(\.difference).reduce(0, +) / Double(hit.count)
        let score = (mean + peak) / 2 - bias
        let sign = score > 0 ? 1.0 : -1.0
        guard abs(score) >= max(6, 3 * noise),
            hit.filter({ ($0.difference - bias) * sign >= 3 }).count >= 2
        else { return .uncertain }
        return .transmitter(score > 0 ? 1 : 2)
    }
}
